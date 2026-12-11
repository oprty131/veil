package main

import (
	"bytes"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/rtcp"
	"github.com/pion/webrtc/v4"
)

type Server struct {
	cfg    Config
	api    *webrtc.API
	rooms  *RoomManager
	client *http.Client
}

type RoomManager struct {
	mu    sync.RWMutex
	rooms map[string]*Room
	srv   *Server
}

type Room struct {
	id     string
	mu     sync.RWMutex
	peers  map[string]*Peer
	tracks map[string]*PublishedTrack
	srv    *Server
}

type PublishedTrack struct {
	id        string
	streamID  string
	kind      webrtc.RTPCodecType
	local     *webrtc.TrackLocalStaticRTP
	remote    *webrtc.TrackRemote
	publisher *Peer
	room      *Room
}

type Peer struct {
	id      string
	session string
	room    *Room
	srv     *Server
	pub     *webrtc.PeerConnection
	sub     *webrtc.PeerConnection
	closed  atomic.Bool
	// Screen-sharing is an explicit media state, not something clients should
	// infer from the presence of a possibly stale video track.
	screenSharing atomic.Bool
	// One media-join callback per peer connection generation. This is sent
	// only after the publisher ICE connection is actually up, not when the
	// signaling session is accepted.
	mediaReported atomic.Bool

	trackMu      sync.Mutex
	subTracks    map[string]*webrtc.RTPSender
	subTrackRefs map[string]*PublishedTrack
	pendingAdds  map[string]*PublishedTrack
	pendingDrop  map[string]bool

	negMu          sync.Mutex
	negotiating    bool
	pending        bool
	awaitingAnswer bool

	candMu        sync.Mutex
	pubCandidates []webrtc.ICECandidateInit
	subCandidates []webrtc.ICECandidateInit
}

func NewServer(cfg Config) (*Server, error) {
	se := webrtc.SettingEngine{}
	se.SetNAT1To1IPs([]string{cfg.PublicIP}, webrtc.ICECandidateTypeHost)
	se.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
	se.SetIncludeLoopbackCandidate(false)
	se.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	if err := se.SetEphemeralUDPPortRange(cfg.UDPPortMin, cfg.UDPPortMax); err != nil {
		return nil, fmt.Errorf("udp port range: %w", err)
	}
	// Offer only VP8 video + Opus audio. This is the one video codec every
	// libwebrtc client (Android and iOS) always has. Forwarding the publisher's
	// exact H.264 profile made SetRemoteDescription fail on the subscriber
	// with "codec is not supported by remote", which left both camera and
	// screen shares black. The SFU does not transcode, so the negotiation must
	// land on a codec both sides can actually encode and decode.
	me := &webrtc.MediaEngine{}
	if err := me.RegisterCodec(webrtc.RTPCodecParameters{
		RTPCodecCapability: webrtc.RTPCodecCapability{
			MimeType:  webrtc.MimeTypeVP8,
			ClockRate: 90000,
			RTCPFeedback: []webrtc.RTCPFeedback{
				{Type: "nack"},
				{Type: "nack", Parameter: "pli"},
				{Type: "goog-remb"},
			},
		},
		PayloadType: 96,
	}, webrtc.RTPCodecTypeVideo); err != nil {
		return nil, fmt.Errorf("vp8 codec: %w", err)
	}
	if err := me.RegisterCodec(webrtc.RTPCodecParameters{
		RTPCodecCapability: webrtc.RTPCodecCapability{
			MimeType:  webrtc.MimeTypeOpus,
			ClockRate: 48000,
			Channels:  2,
			RTCPFeedback: []webrtc.RTCPFeedback{
				{Type: "transport-cc"},
			},
		},
		PayloadType: 111,
	}, webrtc.RTPCodecTypeAudio); err != nil {
		return nil, fmt.Errorf("opus codec: %w", err)
	}
	api := webrtc.NewAPI(webrtc.WithMediaEngine(me), webrtc.WithSettingEngine(se))

	s := &Server{
		cfg:    cfg,
		api:    api,
		client: &http.Client{Timeout: 8 * time.Second},
	}
	s.rooms = &RoomManager{rooms: map[string]*Room{}, srv: s}
	return s, nil
}

func (s *Server) Handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", s.handleHealth)
	mux.HandleFunc("/signal", s.handleSignal)
	mux.HandleFunc("/", s.handleIndex)
	return mux
}

func (s *Server) Close() {
	s.rooms.mu.Lock()
	rooms := make([]*Room, 0, len(s.rooms.rooms))
	for _, r := range s.rooms.rooms {
		rooms = append(rooms, r)
	}
	s.rooms.mu.Unlock()
	for _, r := range rooms {
		r.mu.RLock()
		peers := make([]*Peer, 0, len(r.peers))
		for _, p := range r.peers {
			peers = append(peers, p)
		}
		r.mu.RUnlock()
		for _, p := range peers {
			p.close()
		}
	}
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	rooms, peers := s.rooms.counts()
	writeJSON(w, http.StatusOK, map[string]any{
		"ok": true, "service": "veil-sfu", "rooms": rooms, "peers": peers,
		"udpPortMin": s.cfg.UDPPortMin, "udpPortMax": s.cfg.UDPPortMax,
	})
}

type signalRequest struct {
	CallID string          `json:"callId"`
	UserID string          `json:"userId"`
	Data   json.RawMessage `json:"data"`
}

type signalData struct {
	Type      string                   `json:"type"`
	PC        string                   `json:"pc"`
	Session   string                   `json:"session,omitempty"`
	SDP       string                   `json:"sdp"`
	Screen    *bool                    `json:"screen,omitempty"`
	Candidate *webrtc.ICECandidateInit `json:"candidate,omitempty"`
}

func (s *Server) handleSignal(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	if subtle.ConstantTimeCompare([]byte(r.Header.Get("X-Veil-SFU-Secret")), []byte(s.cfg.SharedSecret)) != 1 {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "unauthorized"})
		return
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, 256*1024))
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "read body"})
		return
	}
	var req signalRequest
	if err := json.Unmarshal(body, &req); err != nil || req.CallID == "" || req.UserID == "" || len(req.Data) == 0 {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid request"})
		return
	}
	var data signalData
	if err := json.Unmarshal(req.Data, &data); err != nil || data.Type == "" {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalid data"})
		return
	}
	if err := s.handlePeerSignal(req.CallID, req.UserID, data); err != nil {
		slog.Warn("signal rejected", "call", req.CallID, "user", req.UserID, "type", data.Type, "err", err)
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (s *Server) handlePeerSignal(callID, userID string, data signalData) error {
	switch data.Type {
	case "join":
		return s.join(callID, userID, data.Session)
	case "leave":
		if room := s.rooms.get(callID); room != nil {
			if p := room.getPeer(userID); p != nil {
				// A leave is scoped to one client connection. Ending a call and
				// immediately starting another used to reuse the room, so the
				// delayed leave from the old connection could close the peer
				// that had just joined. Ignore it unless it is the same session.
				if data.Session == "" || p.session == "" || data.Session == p.session {
					p.close()
				}
			}
		}
		return nil
	case "offer", "answer", "candidate", "media-state":
		room := s.rooms.get(callID)
		if room == nil {
			return errors.New("call is not active")
		}
		p := room.getPeer(userID)
		if p == nil {
			return errors.New("participant is not joined")
		}
		if data.Session != "" && p.session != "" && data.Session != p.session {
			return errors.New("stale call session")
		}
		if data.Type == "media-state" {
			if data.Screen == nil {
				return errors.New("missing screen state")
			}
			p.screenSharing.Store(*data.Screen)
			room.broadcastMediaState(p, *data.Screen)
			return nil
		}
		return p.handleSignal(data)
	default:
		return fmt.Errorf("unknown signal type %q", data.Type)
	}
}

func (s *Server) join(callID, userID, session string) error {
	room := s.rooms.getOrCreate(callID)
	// A mobile client can reconnect after an ICE failure without leaving the
	// backend call. Replace its stale peer instead of returning early: the old
	// path replied with no `joined` signal, so the client waited until its
	// join timeout even though the SFU still held a dead peer connection.
	//
	// Add the replacement before closing the old peer. Closing the only peer
	// in a room removes that room from the manager, so the old order created a
	// new peer inside an orphaned room and every subsequent offer was rejected
	// with "call is not active" — the second call appeared stuck Connecting.
	existing := room.getPeer(userID)
	p, err := s.newPeer(room, userID)
	if err != nil {
		return err
	}
	p.session = session
	room.addPeer(p)
	if existing != nil {
		// Drop the old publisher's tracks before the replacement starts
		// publishing. Reusing a room used to leave `alice:veil-audio` in the
		// room while the new session tried to register the same id, so the
		// second call connected at the ICE level but forwarded no media.
		room.removePublisherTracks(existing)
		existing.close()
	}

	// The subscriber PC is server-offered. Add tracks that already exist.
	for _, t := range room.snapshotTracks() {
		// Never forward a user's own screen-extension track back to their main
		// client; only the other participant should render a screen share.
		if t.publisher != p && !sameUser(t.publisher.id, p.id) {
			if err := p.addSubTrack(t); err != nil {
				slog.Warn("add existing track", "err", err)
			}
		}
	}
	// A joiner needs the current screen state of everyone else, even before
	// the first screen frame reaches its subscriber connection.
	for _, other := range room.otherPeers(p) {
		if sameUser(other.id, p.id) {
			continue
		}
		if other.screenSharing.Load() {
			p.notify(map[string]any{"type": "media-state", "from": other.id, "screen": true})
		}
	}
	p.notify(map[string]any{"type": "joined", "callId": callID, "peerId": userID})
	return nil
}

func (r *Room) otherPeers(exclude *Peer) []*Peer {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]*Peer, 0, len(r.peers))
	for _, p := range r.peers {
		if p != exclude {
			out = append(out, p)
		}
	}
	return out
}

func sameUser(a, b string) bool {
	return strings.SplitN(a, ":", 2)[0] == strings.SplitN(b, ":", 2)[0]
}

func (r *Room) broadcastMediaState(from *Peer, screen bool) {
	for _, other := range r.otherPeers(from) {
		if sameUser(other.id, from.id) {
			continue
		}
		other.notify(map[string]any{"type": "media-state", "from": from.id, "screen": screen})
	}
}

func (s *Server) newPeer(room *Room, userID string) (*Peer, error) {
	p := &Peer{
		id: userID, room: room, srv: s,
		subTracks: map[string]*webrtc.RTPSender{}, subTrackRefs: map[string]*PublishedTrack{},
		pendingAdds: map[string]*PublishedTrack{}, pendingDrop: map[string]bool{},
	}
	pub, err := s.newPeerConnection(p, "pub")
	if err != nil {
		return nil, err
	}
	sub, err := s.newPeerConnection(p, "sub")
	if err != nil {
		_ = pub.Close()
		return nil, err
	}
	p.pub, p.sub = pub, sub
	pub.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) { p.onTrack(track) })
	sub.OnNegotiationNeeded(func() { p.requestNegotiation() })
	return p, nil
}

func (s *Server) newPeerConnection(p *Peer, pcKind string) (*webrtc.PeerConnection, error) {
	cfg := webrtc.Configuration{}
	if len(s.cfg.STUNURLs) > 0 {
		cfg.ICEServers = []webrtc.ICEServer{{URLs: s.cfg.STUNURLs}}
	}
	pc, err := s.api.NewPeerConnection(cfg)
	if err != nil {
		return nil, err
	}
	pc.OnICECandidate(func(c *webrtc.ICECandidate) {
		if c == nil {
			return
		}
		go p.notify(map[string]any{"type": "candidate", "pc": pcKind, "candidate": c.ToJSON()})
	})
	pc.OnConnectionStateChange(func(state webrtc.PeerConnectionState) {
		if state == webrtc.PeerConnectionStateConnected && pcKind == "pub" &&
			p.mediaReported.CompareAndSwap(false, true) {
			go p.srv.notify(p.room.id, p.id, map[string]any{"type": "sfu-joined"})
		}
		if state == webrtc.PeerConnectionStateFailed {
			p.close()
		}
	})
	return pc, nil
}

func (p *Peer) handleSignal(data signalData) error {
	switch data.Type {
	case "offer":
		if data.PC != "pub" {
			return errors.New("offers are only accepted on the publisher connection")
		}
		if data.SDP == "" {
			return errors.New("missing sdp")
		}
		if err := p.pub.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: data.SDP}); err != nil {
			return err
		}
		p.flushCandidates(true)
		answer, err := p.pub.CreateAnswer(nil)
		if err != nil {
			return err
		}
		if err := p.pub.SetLocalDescription(answer); err != nil {
			return err
		}
		p.notify(map[string]any{"type": "answer", "pc": "pub", "sdp": answer.SDP})
		return nil
	case "answer":
		if data.PC != "sub" {
			return errors.New("answers are only accepted on the subscriber connection")
		}
		if data.SDP == "" {
			return errors.New("missing sdp")
		}
		if err := p.sub.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: data.SDP}); err != nil {
			local := ""
			if d := p.sub.LocalDescription(); d != nil {
				local = sdpCodecs(d.SDP)
			}
			slog.Warn("answer rejected", "peer", p.id, "err", err,
				"localCodecs", local, "remoteCodecs", sdpCodecs(data.SDP))
			return err
		}
		p.flushCandidates(false)
		p.answerReceived()
		return nil
	case "candidate":
		if data.Candidate == nil {
			return errors.New("missing candidate")
		}
		if data.PC == "pub" {
			return p.addCandidate(p.pub, *data.Candidate, true)
		}
		if data.PC == "sub" {
			return p.addCandidate(p.sub, *data.Candidate, false)
		}
		return errors.New("invalid pc")
	default:
		return fmt.Errorf("invalid peer signal %q", data.Type)
	}
}

func sdpCodecs(sdp string) string {
	var names []string
	for _, line := range strings.Split(sdp, "\r\n") {
		if !strings.HasPrefix(line, "a=rtpmap:") {
			continue
		}
		parts := strings.SplitN(line, " ", 2)
		if len(parts) == 2 {
			names = append(names, strings.TrimSpace(parts[1]))
		}
	}
	return strings.Join(names, ",")
}

func (p *Peer) addCandidate(pc *webrtc.PeerConnection, c webrtc.ICECandidateInit, pub bool) error {
	if pc.RemoteDescription() == nil {
		p.candMu.Lock()
		if pub {
			p.pubCandidates = append(p.pubCandidates, c)
		} else {
			p.subCandidates = append(p.subCandidates, c)
		}
		p.candMu.Unlock()
		return nil
	}
	return pc.AddICECandidate(c)
}

func (p *Peer) flushCandidates(pub bool) {
	p.candMu.Lock()
	var list []webrtc.ICECandidateInit
	if pub {
		list, p.pubCandidates = p.pubCandidates, nil
	} else {
		list, p.subCandidates = p.subCandidates, nil
	}
	p.candMu.Unlock()
	pc := p.sub
	if pub {
		pc = p.pub
	}
	for _, c := range list {
		if err := pc.AddICECandidate(c); err != nil {
			slog.Warn("add queued candidate", "err", err)
		}
	}
}

func (p *Peer) onTrack(remote *webrtc.TrackRemote) {
	t, err := p.room.addTrack(p, remote)
	if err != nil {
		slog.Warn("publish track", "peer", p.id, "err", err)
		return
	}
	go t.forward()
}

func (p *Peer) requestNegotiation() {
	if p.closed.Load() {
		return
	}
	go p.negotiate()
}

func (p *Peer) negotiate() {
	p.negMu.Lock()
	if p.closed.Load() {
		p.negMu.Unlock()
		return
	}
	if p.negotiating || p.awaitingAnswer {
		p.pending = true
		p.negMu.Unlock()
		return
	}
	p.negotiating = true
	p.negMu.Unlock()

	offer, err := p.sub.CreateOffer(nil)
	if err != nil {
		slog.Warn("create offer", "peer", p.id, "err", err)
		p.negMu.Lock()
		p.negotiating = false
		p.negMu.Unlock()
		return
	}
	if err := p.sub.SetLocalDescription(offer); err != nil {
		slog.Warn("set local offer", "peer", p.id, "err", err)
		p.negMu.Lock()
		p.negotiating = false
		p.negMu.Unlock()
		return
	}
	p.negMu.Lock()
	p.negotiating = false
	p.awaitingAnswer = true
	p.negMu.Unlock()
	p.notify(map[string]any{"type": "offer", "pc": "sub", "sdp": offer.SDP})
}

func (p *Peer) answerReceived() {
	p.negMu.Lock()
	p.awaitingAnswer = false
	adds := p.pendingAdds
	p.pendingAdds = map[string]*PublishedTrack{}
	drops := p.pendingDrop
	p.pendingDrop = map[string]bool{}
	for _, t := range adds {
		_ = p.addSubTrackLocked(t)
	}
	for id := range drops {
		p.removeSubTrackLocked(id)
	}
	pending := p.pending || len(adds) > 0 || len(drops) > 0
	p.pending = false
	p.negMu.Unlock()
	// TrackLocalStaticRTP drops every packet until Bind() happens at the end
	// of this negotiation. The publisher's first keyframe is usually written
	// during that window, so a subscriber would stay black until the encoder
	// happened to emit another keyframe. Ask every subscribed publisher for a
	// fresh keyframe now that the track can actually deliver it.
	p.requestKeyframes()
	// The first PLI can land before TrackLocalStaticRTP.Bind() completes on
	// some Pion/ICE timings. Repeat it briefly so the publisher's keyframe
	// arrives after the track is actually writable.
	go p.keyframeBurst()
	if pending {
		p.requestNegotiation()
	}
}

func (p *Peer) keyframeBurst() {
	for _, wait := range []time.Duration{250 * time.Millisecond, 900 * time.Millisecond, 2 * time.Second} {
		time.Sleep(wait)
		if p.closed.Load() {
			return
		}
		p.requestKeyframes()
	}
}

func (p *Peer) requestKeyframes() {
	p.trackMu.Lock()
	tracks := make([]*PublishedTrack, 0, len(p.subTrackRefs))
	for _, t := range p.subTrackRefs {
		tracks = append(tracks, t)
	}
	p.trackMu.Unlock()
	for _, t := range tracks {
		if t.kind != webrtc.RTPCodecTypeVideo || t.publisher == nil || t.publisher.pub == nil {
			continue
		}
		_ = t.publisher.pub.WriteRTCP([]rtcp.Packet{
			&rtcp.PictureLossIndication{MediaSSRC: uint32(t.remote.SSRC())},
		})
	}
}

func (p *Peer) addSubTrack(t *PublishedTrack) error {
	if p.closed.Load() {
		return nil
	}
	p.negMu.Lock()
	if p.awaitingAnswer || p.negotiating {
		// AddTrack mutates the local SDP immediately. Doing that while the
		// previous offer is still awaiting an answer makes the client's answer
		// cover an older m-line set, and Pion rejects it as "codec is not
		// supported by remote". Queue the track until the answer is in.
		if _, exists := p.pendingDrop[t.id]; exists {
			p.negMu.Unlock()
			return nil
		}
		p.pendingAdds[t.id] = t
		p.pending = true
		p.negMu.Unlock()
		return nil
	}
	err := p.addSubTrackLocked(t)
	p.negMu.Unlock()
	if err == nil {
		p.requestNegotiation()
	}
	return err
}

// addSubTrackLocked expects negMu to be held.
func (p *Peer) addSubTrackLocked(t *PublishedTrack) error {
	if p.closed.Load() {
		return nil
	}
	p.trackMu.Lock()
	if _, exists := p.subTracks[t.id]; exists {
		p.trackMu.Unlock()
		return nil
	}
	p.trackMu.Unlock()

	sender, err := p.sub.AddTrack(t.local)
	if err != nil {
		return err
	}
	p.trackMu.Lock()
	p.subTracks[t.id] = sender
	p.subTrackRefs[t.id] = t
	delete(p.pendingAdds, t.id)
	p.trackMu.Unlock()
	go func() {
		buf := make([]byte, 1500)
		for {
			if _, _, err := sender.Read(buf); err != nil {
				return
			}
		}
	}()
	return nil
}

func (p *Peer) removeSubTrack(id string) {
	p.negMu.Lock()
	if p.awaitingAnswer || p.negotiating {
		delete(p.pendingAdds, id)
		p.pendingDrop[id] = true
		p.pending = true
		p.negMu.Unlock()
		return
	}
	p.removeSubTrackLocked(id)
	p.negMu.Unlock()
	p.requestNegotiation()
}

func (p *Peer) removeSubTrackLocked(id string) {
	p.trackMu.Lock()
	t, ok := p.subTracks[id]
	if ok {
		delete(p.subTracks, id)
		delete(p.subTrackRefs, id)
		delete(p.pendingAdds, id)
	}
	p.trackMu.Unlock()
	if ok {
		_ = p.sub.RemoveTrack(t)
	}
}

func (p *Peer) close() {
	if !p.closed.CompareAndSwap(false, true) {
		return
	}
	p.room.removePeer(p)
	if p.pub != nil {
		_ = p.pub.Close()
	}
	if p.sub != nil {
		_ = p.sub.Close()
	}
}

func (p *Peer) notify(data any) {
	if message, ok := data.(map[string]any); ok && p.session != "" {
		message["session"] = p.session
	}
	p.srv.notify(p.room.id, p.id, data)
}

func (r *Room) addPeer(p *Peer) {
	r.mu.Lock()
	r.peers[p.id] = p
	r.mu.Unlock()
}

func (r *Room) getPeer(id string) *Peer {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.peers[id]
}

func (r *Room) snapshotTracks() []*PublishedTrack {
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]*PublishedTrack, 0, len(r.tracks))
	for _, t := range r.tracks {
		out = append(out, t)
	}
	return out
}

func (r *Room) addTrack(p *Peer, remote *webrtc.TrackRemote) (*PublishedTrack, error) {
	// Include a generation in the internal track id. A rejoin can re-use the
	// same client track id ("veil-audio") while the previous peer is still
	// being torn down; without this the new publisher was rejected as a
	// duplicate and the reconnected call carried no audio or video.
	id := p.id + ":" + strconv.FormatInt(time.Now().UnixNano(), 36) + ":" + remote.ID()
	local, err := webrtc.NewTrackLocalStaticRTP(remote.Codec().RTPCodecCapability, id, remote.StreamID())
	if err != nil {
		return nil, err
	}
	t := &PublishedTrack{id: id, streamID: remote.StreamID(), kind: remote.Kind(), local: local, remote: remote, publisher: p, room: r}

	r.mu.Lock()
	if _, exists := r.tracks[id]; exists {
		r.mu.Unlock()
		return nil, errors.New("duplicate track")
	}
	r.tracks[id] = t
	peers := make([]*Peer, 0, len(r.peers))
	for _, other := range r.peers {
		if other != p {
			peers = append(peers, other)
		}
	}
	r.mu.Unlock()

	for _, other := range peers {
		if sameUser(other.id, p.id) {
			continue
		}
		if err := other.addSubTrack(t); err != nil {
			slog.Warn("forward track", "peer", other.id, "err", err)
		}
	}
	return t, nil
}

// removePublisherTracks detaches every track owned by a peer without touching
// the peer map. A replacement join calls this before closing the old peer so
// subscribers stop receiving the previous session immediately and the room
// never keeps stale `user:track` ids around.
func (r *Room) removePublisherTracks(p *Peer) {
	r.mu.Lock()
	removed := make([]*PublishedTrack, 0)
	for id, t := range r.tracks {
		if t.publisher == p {
			delete(r.tracks, id)
			removed = append(removed, t)
		}
	}
	others := make([]*Peer, 0, len(r.peers))
	for _, other := range r.peers {
		if other != p {
			others = append(others, other)
		}
	}
	r.mu.Unlock()

	for _, t := range removed {
		for _, other := range others {
			other.removeSubTrack(t.id)
		}
	}
	if p.screenSharing.Swap(false) {
		for _, other := range others {
			if sameUser(other.id, p.id) {
				continue
			}
			other.notify(map[string]any{"type": "media-state", "from": p.id, "screen": false})
		}
	}
}

func (r *Room) removePeer(p *Peer) {
	r.mu.Lock()
	if r.peers[p.id] != p {
		r.mu.Unlock()
		return
	}
	delete(r.peers, p.id)
	removed := make([]*PublishedTrack, 0)
	for id, t := range r.tracks {
		if t.publisher == p {
			delete(r.tracks, id)
			removed = append(removed, t)
		}
	}
	others := make([]*Peer, 0, len(r.peers))
	for _, other := range r.peers {
		others = append(others, other)
	}
	empty := len(r.peers) == 0
	r.mu.Unlock()

	for _, t := range removed {
		for _, other := range others {
			other.removeSubTrack(t.id)
		}
	}
	if p.screenSharing.Swap(false) {
		for _, other := range others {
			if sameUser(other.id, p.id) {
				continue
			}
			other.notify(map[string]any{"type": "media-state", "from": p.id, "screen": false})
		}
	}
	if empty {
		r.srv.rooms.remove(r.id)
	}
}

func (t *PublishedTrack) forward() {
	defer t.room.removeTrack(t)
	for {
		pkt, _, err := t.remote.ReadRTP()
		if err != nil {
			break
		}
		if err := t.local.WriteRTP(pkt); err != nil {
			break
		}
	}
}

func (r *Room) removeTrack(t *PublishedTrack) {
	r.mu.Lock()
	if r.tracks[t.id] != t {
		r.mu.Unlock()
		return
	}
	delete(r.tracks, t.id)
	peers := make([]*Peer, 0, len(r.peers))
	for _, p := range r.peers {
		peers = append(peers, p)
	}
	r.mu.Unlock()
	for _, p := range peers {
		p.removeSubTrack(t.id)
	}
}

func (r *RoomManager) get(id string) *Room {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.rooms[id]
}

func (r *RoomManager) getOrCreate(id string) *Room {
	r.mu.Lock()
	defer r.mu.Unlock()
	if room := r.rooms[id]; room != nil {
		return room
	}
	room := &Room{id: id, peers: map[string]*Peer{}, tracks: map[string]*PublishedTrack{}, srv: r.srv}
	r.rooms[id] = room
	return room
}

func (r *RoomManager) remove(id string) {
	r.mu.Lock()
	delete(r.rooms, id)
	r.mu.Unlock()
}

func (r *RoomManager) counts() (int, int) {
	r.mu.RLock()
	rooms := make([]*Room, 0, len(r.rooms))
	for _, room := range r.rooms {
		rooms = append(rooms, room)
	}
	r.mu.RUnlock()
	peers := 0
	for _, room := range rooms {
		room.mu.RLock()
		peers += len(room.peers)
		room.mu.RUnlock()
	}
	return len(rooms), peers
}

func (s *Server) notify(callID, userID string, data any) {
	payload, err := json.Marshal(map[string]any{"callId": callID, "userId": userID, "data": data})
	if err != nil {
		slog.Warn("marshal callback", "err", err)
		return
	}
	var lastErr error
	for attempt := 0; attempt < 3; attempt++ {
		if attempt > 0 {
			time.Sleep(time.Duration(attempt) * 150 * time.Millisecond)
		}
		req, err := http.NewRequest(http.MethodPost, s.cfg.APIURL, bytes.NewReader(payload))
		if err != nil {
			lastErr = err
			break
		}
		req.Header.Set("Content-Type", "application/json")
		req.Header.Set("X-Veil-SFU-Secret", s.cfg.APISecret)
		resp, err := s.client.Do(req)
		if err != nil {
			lastErr = err
			continue
		}
		_, _ = io.Copy(io.Discard, resp.Body)
		_ = resp.Body.Close()
		if resp.StatusCode >= 200 && resp.StatusCode < 300 {
			return
		}
		lastErr = fmt.Errorf("callback status %d", resp.StatusCode)
	}
	slog.Warn("callback failed", "call", callID, "user", userID, "err", lastErr)
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func (s *Server) handleIndex(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != "/" {
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	_, _ = io.WriteString(w, "Veil SFU\n")
}
