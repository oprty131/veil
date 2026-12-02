# Veil device checklist

Run these on real hardware; simulators cannot validate microphone, camera,
screen capture, CallKit, FCM or peer-to-peer media.

## Calls

1. Voice call: start an audio call. Both sides show **Camera off** on entry.
2. Voice call: tap **Camera**. The system camera prompt appears the first time.
   Local preview appears, the remote side sees video, and stopping the camera
   leaves the call connected.
3. Video call: start a video call. Both sides start with the camera on.
4. Seek/rotate: in a video call, rotate the device and confirm the remote
   preview and the local PiP keep playing.
5. Screen share (iOS): tap **Share**, choose **Veil Broadcast**, and confirm the
   other side sees the whole screen (not just Veil). Start sharing again after
   the call has run past the 15-minute token expiry; the Rust core must refresh
   the token instead of reporting that the server did not create a session.
   Lock the phone and switch apps while it is running; the remote side must keep
   receiving frames.
6. Screen share (Android): accept the MediaProjection prompt; the remote side
   sees the screen. Stopping removes the shared frames and the call stays up.
7. Drop/rejoin: toggle airplane mode for five seconds. The call should show
   reconnecting and recover, or fail with a visible error instead of hanging.
8. End from each side: both clients leave the call screen and return to the DM.
9. Call menu: the call uses a Discord-style draggable bottom sheet. Drag the
   handle (or tap the participants icon) to expand it. It contains the control
   row, **Share Your Screen**, Deafen, Invite, Noise Suppression, the activity
   debug rows, Voice Settings and Open Debug Panel. A **Sharing screen** pill is
   visible while screen sharing.
10. Active call recovery: close Veil while a caller is still ringing, then open
    Veil again. `/v1/calls/active` must restore the incoming-call dialog. If the
    caller already hung up, the conversation must show the missed call log.
11. Phone dialer: use an account whose username is a phone number. An audio call
    opens the system Phone app (iOS) or places/opens the call in the system
    dialer (Android), not a Veil media call.
11. Call log: the entry is a centered card, not a normal bubble. It has no reply
    swipe, edit, copy or delete menu. A declined 1:1 call shows one
    **Declined call** card and never a second **Missed call** card.
12. Video playback (iOS): tap the video to hide the seek bar, play/pause and top
    buttons; tap again to bring them back. Pausing keeps the controls visible.

## iOS

- CallKit recents: place a Veil call, open Phone > Recents, and confirm the call
  is listed. Tap it and confirm Veil starts a new call to that conversation.
- Incoming CallKit: with Veil open or recently backgrounded, call that device.
  The lock-screen/green-bar Accept/Decline UI must appear; accepting connects
  the Veil call.
- DM: swipe right from the left screen edge. The conversation view follows the
  finger and the conversation list appears when the threshold is crossed.
- Multi-photo message: tap a photo, swipe through the gallery, and confirm the
  page counter matches the number of photos.
- Search this DM: filter by Photos/Videos/Files/Voice and Today/7 days/30 days;
  tap a result and confirm the message is highlighted.
- Attachments: tap **+**. The keyboard must disappear and an inline panel must
  show Camera, Photos, Files and a grid of recent photos. Tap several photos;
  numbered badges and the pending strip must appear, and the panel must stay
  open. Tap the text field to bring the keyboard back.

## Android

- Launch: install over the previous APK (same signing key) and confirm the app
  reaches the conversation list. WebRTC is no longer loaded during startup, so
  a broken native library cannot crash the launcher.
- Calls: start and accept voice/video calls on a physical device. The app must
  not crash when opening the camera, toggling camera, or locking the screen.
  Samsung devices now use Camera1 first to avoid their Camera2 HAL abort.
- Volume: while a call is visible, press the hardware volume keys. The in-call
  voice volume slider must move, not the ringer.
- Permissions: starting a native call must not ask for Nearby devices. Android
  handles Bluetooth routing without Veil requesting BLUETOOTH_CONNECT.
- Attachments: tap **+**. The keyboard must disappear and an inline panel must
  show Camera, Photos, Files and a grid of recent images. Allow the photo
  permission prompt once; tap several photos and confirm numbered selection
  badges and the pending strip. Tap the text field to restore the keyboard.
- DM: choose **Settings > Gestures > Reply swipe** and test both left and right
  reply directions; the affordance must sit on the matching side.
- Multi-photo message: tap a photo, swipe the gallery, and confirm all photos
  are present.
- Search this DM: apply kind and date filters; tapping a result scrolls to it.
- Screen share: accept the MediaProjection prompt; the remote side sees the
  screen. Stopping removes the shared frames.
- Browser: open a link, verify photos/videos render, and use **Open in browser**
  to hand the current URL to the system browser.
- Media: open a photo or video and use **Open in browser** and **Download**.
  Long-press an image, video, file or voice note and confirm a menu appears with
  Reply, Open in browser, Download and Delete message (your own messages). The
  reply quote must say Photo/Video/Voice message, not a filename.
- Albums: send 10 images including one landscape first photo. Confirm the first
  image spans the width and the remaining nine sit in a compact three-column
  grid, matching the iOS mosaic.
- Large upload: send a 3+ minute phone video. It must upload without the old
  90-second timeout and must not be routed through Cloudflare's body limit.
- Cloudflare: fetch an attachment twice and confirm the second response has
  `x-veil-cache: HIT` and no VPS request. A video range request warms the full
  object, and the next range is served from the edge.
- Notifications: enable message notifications, verify Settings shows **FCM
  registered**, swipe Veil out of Recents, then send several messages from
  another account. Each message must arrive as its own high-priority heads-up
  banner, even after the previous notification is dismissed and even after the
  Veil process is killed. Tapping it opens that conversation. No system
  notification should appear while Veil is foregrounded. The server sends a
  notification payload so Android draws it without starting the app process;
  the data payload is retained for the conversation tap target.
- Phone dialer: with a numeric username, the call opens the system phone app;
  granting CALL_PHONE places it directly, denying it still opens the dialer.

## Windows

- Voice call: **Camera** creates a video track without restarting the call.
- **Share screen** opens the Chromium display picker; stopping removes the
  screen track and republishes the call.

## Verified in CI

- Unsigned iOS IPA contains `Payload/Veil.app/PlugIns/VeilBroadcast.appex` with
  `RPBroadcastProcessModeSampleBuffer` and no App Group entitlements.
- iOS simulator UI tests cover opening a DM, the newest-message jump, the
  left-edge swipe, links, notifications settings, and profile/password fields.
- Android release + debug APKs compile with `google-services.json` and the FCM
  receiver.
- API TypeScript typecheck and build pass; FCM service-account OAuth exchange
  succeeds.

## Known gaps

- FCM delivery after the user taps Android Settings > Force stop cannot work by
  platform design. Swiping the app out of Recents is supported.
- CallKit incoming calls require the app process/WebSocket to still be alive;
  without an APNs key a force-quit iPhone cannot receive a VoIP ring.
- If the iOS Broadcast Extension is started from Control Center without first
  tapping Share inside Veil, it shows an explicit error asking the user to
  start the call/share from the app.
