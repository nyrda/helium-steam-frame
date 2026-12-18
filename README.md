# Helium for the Steam Frame

A build of the [Helium](https://helium.computer) browser for Valve's Steam
Frame headset (SteamOS, arm64), with the patches its video chip and SteamVR
need:

- video decoding on the Frame's chip (V4L2, the Iris driver), for H.264, VP9,
  HEVC and AV1
- a change of the video's size without a garbled picture or a chip fault
- WebRTC's H.264 without a frame of delay
- a graphics process that survives SteamVR changing the screen's refresh rate
- WebXR through SteamVR ("Enter VR" on a page)

The patches come from
[chromium-webxr-steam-frame](https://github.com/mmis1000/chromium-webxr-steam-frame)
and from earlier work on a VR program. Nothing is built yet.
