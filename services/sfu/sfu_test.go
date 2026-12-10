package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media"
)

func TestStaleSessionCannotCloseNewPeer(t *testing.T) {
	cfg := Config{
		Addr: "127.0.0.1:0", PublicIP: "127.0.0.1", APIURL: "http://127.0.0.1:1/callback",
		APISecret: "api-secret", SharedSecret: "test-secret", UDPPortMin: 52000, UDPPortMax: 52100,
	}
	srv, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()

	if err := srv.join("call-2", "alice", "session-old"); err != nil {
		t.Fatal(err)
	}
	if err := srv.join("call-2", "alice", "session-new"); err != nil {
		t.Fatal(err)
	}
	// A delayed leave from the connection that was just replaced must not
	// close the peer created by the new join.
	if err := srv.handlePeerSignal("call-2", "alice", signalData{Type: "leave", Session: "session-old"}); err != nil {
		t.Fatal(err)
	}
	room := srv.rooms.get("call-2")
	peer := room.getPeer("alice")
	if peer == nil || peer.session != "session-new" {
		t.Fatal("stale leave removed the new session peer")
	}
	// The same ordering rule applies to SDP and ICE frames.
	if err := srv.handlePeerSignal("call-2", "alice", signalData{
		Type: "offer", PC: "pub", Session: "session-old", SDP: "v=0",
	}); err == nil {
		t.Fatal("stale offer from the old session was accepted")
	}
	peer.close()
}

type testAPI struct {
	mu      sync.Mutex
	clients map[string]chan signalData
}

func newTestAPI() (*testAPI, *httptest.Server) {
	a := &testAPI{clients: map[string]chan signalData{}}
	mux := http.NewServeMux()
	mux.HandleFunc("/callback", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			CallID string          `json:"callId"`
			UserID string          `json:"userId"`
			Data   json.RawMessage `json:"data"`
		}
		if err := json.NewDecoder(r.Body).Decode(&body); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		var data signalData
		if err := json.Unmarshal(body.Data, &data); err != nil {
			http.Error(w, err.Error(), 400)
			return
		}
		a.mu.Lock()
		ch := a.clients[body.UserID]
		a.mu.Unlock()
		if ch != nil {
			select {
			case ch <- data:
			default:
			}
		}
		w.WriteHeader(204)
	})
	srv := httptest.NewServer(mux)
	return a, srv
}

func (a *testAPI) register(id string) chan signalData {
	ch := make(chan signalData, 100)
	a.mu.Lock()
	a.clients[id] = ch
	a.mu.Unlock()
	return ch
}

type testClient struct {
	id       string
	sfuURL   string
	apiURL   string
	inbox    chan signalData
	session  string
	pub      *webrtc.PeerConnection
	sub      *webrtc.PeerConnection
	gotTrack chan *webrtc.TrackRemote
}

func newTestClient(t *testing.T, id, sfuURL, apiURL string, inbox chan signalData) *testClient {
	t.Helper()
	c := &testClient{id: id, sfuURL: sfuURL, apiURL: apiURL, inbox: inbox, gotTrack: make(chan *webrtc.TrackRemote, 4)}
	var err error
	c.pub, err = webrtc.NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		t.Fatal(err)
	}
	c.sub, err = webrtc.NewPeerConnection(webrtc.Configuration{})
	if err != nil {
		t.Fatal(err)
	}
	c.pub.OnICECandidate(func(cand *webrtc.ICECandidate) {
		if cand == nil {
			return
		}
		c.post(t, signalData{Type: "candidate", PC: "pub", Candidate: ptr(cand.ToJSON())})
	})
	c.sub.OnICECandidate(func(cand *webrtc.ICECandidate) {
		if cand == nil {
			return
		}
		c.post(t, signalData{Type: "candidate", PC: "sub", Candidate: ptr(cand.ToJSON())})
	})
	c.sub.OnTrack(func(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
		select {
		case c.gotTrack <- track:
		default:
		}
	})
	go c.run(t)
	return c
}

func ptr[T any](v T) *T { return &v }

func (c *testClient) post(t *testing.T, data signalData) {
	t.Helper()
	if c.session != "" {
		data.Session = c.session
	}
	payload, _ := json.Marshal(map[string]any{"callId": "call-1", "userId": c.id, "data": data})
	req, _ := http.NewRequest(http.MethodPost, c.sfuURL+"/signal", bytes.NewReader(payload))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("X-Veil-SFU-Secret", "test-secret")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Logf("post %s: %v", data.Type, err)
		return
	}
	resp.Body.Close()
}

func (c *testClient) run(t *testing.T) {
	timeout := time.After(25 * time.Second)
	for {
		select {
		case <-timeout:
			return
		case data := <-c.inbox:
			switch data.Type {
			case "offer":
				if data.PC != "sub" {
					continue
				}
				if err := c.sub.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: data.SDP}); err != nil {
					t.Logf("sub remote: %v", err)
					continue
				}
				answer, err := c.sub.CreateAnswer(nil)
				if err != nil {
					t.Logf("answer: %v", err)
					continue
				}
				if err := c.sub.SetLocalDescription(answer); err != nil {
					t.Logf("sub local: %v", err)
					continue
				}
				c.post(t, signalData{Type: "answer", PC: "sub", SDP: answer.SDP})
			case "answer":
				if data.PC != "pub" {
					continue
				}
				if err := c.pub.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeAnswer, SDP: data.SDP}); err != nil {
					t.Logf("pub remote: %v", err)
				}
			case "candidate":
				if data.Candidate == nil {
					continue
				}
				pc := c.pub
				if data.PC == "sub" {
					pc = c.sub
				}
				if err := pc.AddICECandidate(*data.Candidate); err != nil {
					t.Logf("candidate: %v", err)
				}
			}
		}
	}
}

func TestSFUForwardsScreenTrackAddedAfterJoin(t *testing.T) {
	api, apiSrv := newTestAPI()
	defer apiSrv.Close()
	cfg := Config{
		Addr: "127.0.0.1:0", PublicIP: "127.0.0.1", APIURL: apiSrv.URL + "/callback",
		APISecret: "api-secret", SharedSecret: "test-secret", UDPPortMin: 52000, UDPPortMax: 52100,
	}
	srv, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()
	sfuSrv := httptest.NewServer(srv.Handler())
	defer sfuSrv.Close()

	a := newTestClient(t, "alice", sfuSrv.URL, apiSrv.URL, api.register("alice"))
	b := newTestClient(t, "bob", sfuSrv.URL, apiSrv.URL, api.register("bob"))
	for _, c := range []*testClient{a, b} {
		c.post(t, signalData{Type: "join"})
	}
	time.Sleep(250 * time.Millisecond)

	// Screen capture starts after the call is already connected. Adding this
	// track must trigger a fresh pub offer and a forwarded subscriber track.
	track, err := webrtc.NewTrackLocalStaticSample(
		webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeVP8, ClockRate: 90000},
		"veil-screen",
		"veil",
	)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := a.pub.AddTrack(track); err != nil {
		t.Fatal(err)
	}
	offer, err := a.pub.CreateOffer(nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := a.pub.SetLocalDescription(offer); err != nil {
		t.Fatal(err)
	}
	a.post(t, signalData{Type: "offer", PC: "pub", SDP: offer.SDP})

	go func() {
		for i := 0; i < 200; i++ {
			if err := track.WriteSample(media.Sample{Data: bytes.Repeat([]byte{0x10}, 80), Duration: 33 * time.Millisecond}); err != nil {
				return
			}
			time.Sleep(33 * time.Millisecond)
		}
	}()

	select {
	case remote := <-b.gotTrack:
		if remote.Kind() != webrtc.RTPCodecTypeVideo {
			t.Fatalf("wanted video, got %s", remote.Kind())
		}
		if !strings.Contains(remote.ID(), "veil-screen") {
			t.Fatalf("unexpected forwarded track id %q", remote.ID())
		}
		packet, _, err := remote.ReadRTP()
		if err != nil {
			t.Fatalf("read remote rtp: %v", err)
		}
		if packet == nil || len(packet.Payload) == 0 {
			t.Fatalf("empty screen rtp")
		}
	case <-time.After(20 * time.Second):
		t.Fatal("timed out waiting for forwarded screen track")
	}
}

func TestMediaStateBroadcastAndStop(t *testing.T) {
	api, apiSrv := newTestAPI()
	defer apiSrv.Close()
	cfg := Config{
		Addr: "127.0.0.1:0", PublicIP: "127.0.0.1", APIURL: apiSrv.URL + "/callback",
		APISecret: "api-secret", SharedSecret: "test-secret", UDPPortMin: 52000, UDPPortMax: 52100,
	}
	srv, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()
	bob := api.register("bob")
	if err := srv.join("call-media", "alice", "session-a"); err != nil {
		t.Fatal(err)
	}
	if err := srv.join("call-media", "bob", "session-b"); err != nil {
		t.Fatal(err)
	}
	// Drain the join notifications before looking for the media state.
	time.Sleep(50 * time.Millisecond)
	for len(bob) > 0 {
		<-bob
	}
	if err := srv.handlePeerSignal("call-media", "alice", signalData{
		Type: "media-state", Screen: ptr(true), Session: "session-a",
	}); err != nil {
		t.Fatal(err)
	}
	select {
	case data := <-bob:
		if data.Type != "media-state" || data.Screen == nil || !*data.Screen {
			t.Fatalf("wanted screen=true, got %+v", data)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("media-state was not relayed")
	}
	if err := srv.handlePeerSignal("call-media", "alice", signalData{
		Type: "leave", Session: "session-a",
	}); err != nil {
		t.Fatal(err)
	}
	deadline := time.After(3 * time.Second)
	for {
		select {
		case data := <-bob:
			if data.Type == "media-state" && data.Screen != nil && !*data.Screen {
				return
			}
		case <-deadline:
			t.Fatal("screen=false was not sent after the publisher disconnected")
		}
	}
}

func TestScreenExtensionPeerRelaysMediaState(t *testing.T) {
	api, apiSrv := newTestAPI()
	defer apiSrv.Close()
	cfg := Config{
		Addr: "127.0.0.1:0", PublicIP: "127.0.0.1", APIURL: apiSrv.URL + "/callback",
		APISecret: "api-secret", SharedSecret: "test-secret", UDPPortMin: 52000, UDPPortMax: 52100,
	}
	srv, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()
	alice := api.register("alice")
	if err := srv.join("call-screen", "bob:screen", "broadcast-a"); err != nil {
		t.Fatal(err)
	}
	if err := srv.join("call-screen", "alice", "session-a"); err != nil {
		t.Fatal(err)
	}
	time.Sleep(50 * time.Millisecond)
	for len(alice) > 0 {
		<-alice
	}
	if err := srv.handlePeerSignal("call-screen", "bob:screen", signalData{
		Type: "media-state", Screen: ptr(true), Session: "broadcast-a",
	}); err != nil {
		t.Fatal(err)
	}
	select {
	case data := <-alice:
		if data.Type != "media-state" || data.Screen == nil || !*data.Screen {
			t.Fatalf("wanted screen=true from the extension peer, got %+v", data)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("media-state from a screen extension peer was not relayed")
	}
}

func TestRejoinSameRoomForwardsNewPublisherTracks(t *testing.T) {
	api, apiSrv := newTestAPI()
	defer apiSrv.Close()
	cfg := Config{
		Addr: "127.0.0.1:0", PublicIP: "127.0.0.1", APIURL: apiSrv.URL + "/callback",
		APISecret: "api-secret", SharedSecret: "test-secret", UDPPortMin: 52000, UDPPortMax: 52100,
	}
	srv, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()
	sfuSrv := httptest.NewServer(srv.Handler())
	defer sfuSrv.Close()

	bob := newTestClient(t, "bob", sfuSrv.URL, apiSrv.URL, api.register("bob"))
	bob.session = "bob-session"
	bob.post(t, signalData{Type: "join"})

	alice := newTestClient(t, "alice", sfuSrv.URL, apiSrv.URL, api.register("alice"))
	alice.session = "alice-old"
	alice.post(t, signalData{Type: "join"})
	time.Sleep(250 * time.Millisecond)

	publish := func(client *testClient, marker byte) *webrtc.TrackLocalStaticSample {
		t.Helper()
		track, err := webrtc.NewTrackLocalStaticSample(
			webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2},
			"veil-audio",
			"veil",
		)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := client.pub.AddTrack(track); err != nil {
			t.Fatal(err)
		}
		offer, err := client.pub.CreateOffer(nil)
		if err != nil {
			t.Fatal(err)
		}
		if err := client.pub.SetLocalDescription(offer); err != nil {
			t.Fatal(err)
		}
		client.post(t, signalData{Type: "offer", PC: "pub", SDP: offer.SDP})
		go func() {
			for i := 0; i < 120; i++ {
				if err := track.WriteSample(media.Sample{Data: bytes.Repeat([]byte{marker}, 160), Duration: 20 * time.Millisecond}); err != nil {
					return
				}
				time.Sleep(20 * time.Millisecond)
			}
		}()
		return track
	}

	publish(alice, 0x11)
	select {
	case <-bob.gotTrack:
	case <-time.After(20 * time.Second):
		t.Fatal("first publisher track was not forwarded")
	}

	// A new client for the same account replaces the old SFU peer. This is the
	// "end a call, start another / reconnect" path that used to collide on
	// `alice:veil-audio` and silently drop the replacement track.
	rejoined := newTestClient(t, "alice", sfuSrv.URL, apiSrv.URL, api.register("alice"))
	rejoined.session = "alice-new"
	rejoined.post(t, signalData{Type: "join"})
	time.Sleep(250 * time.Millisecond)
	publish(rejoined, 0x22)
	select {
	case remote := <-bob.gotTrack:
		if remote.Kind() != webrtc.RTPCodecTypeAudio {
			t.Fatalf("wanted audio, got %s", remote.Kind())
		}
		packet, _, err := remote.ReadRTP()
		if err != nil {
			t.Fatalf("read replacement rtp: %v", err)
		}
		if packet == nil || len(packet.Payload) == 0 {
			t.Fatal("empty replacement rtp")
		}
	case <-time.After(20 * time.Second):
		t.Fatal("replacement publisher track was not forwarded")
	}
}

func TestSFUForwardsAudio(t *testing.T) {
	api, apiSrv := newTestAPI()
	defer apiSrv.Close()
	cfg := Config{
		Addr: "127.0.0.1:0", PublicIP: "127.0.0.1", APIURL: apiSrv.URL + "/callback",
		APISecret: "api-secret", SharedSecret: "test-secret", UDPPortMin: 52000, UDPPortMax: 52100,
	}
	srv, err := NewServer(cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Close()
	sfuSrv := httptest.NewServer(srv.Handler())
	defer sfuSrv.Close()

	a := newTestClient(t, "alice", sfuSrv.URL, apiSrv.URL, api.register("alice"))
	b := newTestClient(t, "bob", sfuSrv.URL, apiSrv.URL, api.register("bob"))
	for _, c := range []*testClient{a, b} {
		c.post(t, signalData{Type: "join"})
	}
	time.Sleep(250 * time.Millisecond)

	track, err := webrtc.NewTrackLocalStaticSample(webrtc.RTPCodecCapability{MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2}, "audio", "alice")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := a.pub.AddTrack(track); err != nil {
		t.Fatal(err)
	}
	offer, err := a.pub.CreateOffer(nil)
	if err != nil {
		t.Fatal(err)
	}
	if err := a.pub.SetLocalDescription(offer); err != nil {
		t.Fatal(err)
	}
	a.post(t, signalData{Type: "offer", PC: "pub", SDP: offer.SDP})

	go func() {
		for i := 0; i < 200; i++ {
			if err := track.WriteSample(media.Sample{Data: bytes.Repeat([]byte{0x00}, 160), Duration: 20 * time.Millisecond}); err != nil {
				return
			}
			time.Sleep(20 * time.Millisecond)
		}
	}()

	select {
	case remote := <-b.gotTrack:
		if remote.Kind() != webrtc.RTPCodecTypeAudio {
			t.Fatalf("wanted audio, got %s", remote.Kind())
		}
		packet, _, err := remote.ReadRTP()
		if err != nil {
			t.Fatalf("read remote rtp: %v", err)
		}
		if packet == nil || len(packet.Payload) == 0 {
			t.Fatalf("empty rtp")
		}
		t.Logf("received %s track %s from bob subscriber pc", remote.Kind(), remote.ID())
	case <-time.After(20 * time.Second):
		t.Fatal("timed out waiting for forwarded audio")
	}
	_ = fmt.Sprintf("%v", b)
}
