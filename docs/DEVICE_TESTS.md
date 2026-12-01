# Veil device checklist

Run these on real hardware; simulators cannot validate microphone, camera,
screen capture or peer-to-peer media.

## Calls

1. Voice call: start an audio call. Both sides show **Camera off** on entry.
2. Voice call: tap **Camera**. Local preview appears, the remote side sees
   video, and stopping the camera leaves the call connected.
3. Video call: start a video call. Both sides start with the camera on.
4. Seek/rotate: in a video call, rotate the device and confirm the remote
   preview and the local PiP keep playing.
5. Screen share (iOS/Android): start sharing, confirm the other side sees the
   shared screen, then stop and confirm the call returns to camera/voice.
6. Screen share (Windows): use **Share screen**, pick a window, confirm the
   remote side sees it, then **Stop share**.
7. Drop/rejoin: toggle airplane mode for five seconds. The call should show
   reconnecting and recover, or fail with a visible error instead of hanging.
8. End from each side: both clients leave the call screen and return to the DM.

## iOS

- DM: swipe right from the left screen edge. The conversation list appears
  without pressing the back chevron.
- Multi-photo message: tap a photo, swipe through the gallery, and confirm the
  page counter matches the number of photos.
- Search this DM: filter by Photos/Videos/Files/Voice and Today/7 days/30 days;
  tap a result and confirm the message is highlighted.

## Android

- DM: swipe right from the left edge. The conversation list appears.
- Multi-photo message: tap a photo, swipe the gallery, and confirm all photos
  are present.
- Search this DM: apply kind and date filters; tapping a result scrolls to it.
- Screen share: accept the MediaProjection prompt; the remote side sees the
  screen. Stopping removes the shared frames.

## Windows

- Voice call: **Camera** creates a video track without restarting the call.
- **Share screen** opens the Chromium display picker; stopping removes the
  screen track and republishes the call.

## Known gaps

- iOS system-wide screen sharing needs a Broadcast Upload Extension; the
  current ReplayKit capture shares the Veil app window.
- Windows still needs the multi-photo gallery, in-DM search and Discord-style
  composer menu.
