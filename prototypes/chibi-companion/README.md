# Follow Track — Chibi AI Companion Prototype

This is an isolated prototype. It does not replace or modify the current learning-guide conversation flow.

## Run locally

From the repository root:

```bash
python -m http.server 5500
```

Open:

`http://localhost:5500/prototypes/chibi-companion/`

The prototype loads Three.js 0.186 from jsDelivr, so an internet connection is required.

## Included in this prototype

- Procedurally built, gender-neutral chibi character (no paid or downloaded model asset).
- Three.js rendering with soft lighting and a transparent canvas.
- Idle floating, head movement, blinking and gaze/pose changes.
- Listening, thinking, happy, hello and goodbye states.
- Wave gesture and smile changes.
- Browser SpeechSynthesis voice playback with English voice selection, pitch and rate tuning.
- Animated mouth movement while speech plays.

## Important limitations

- The mouth animation is a timed approximation, **not phoneme/viseme-accurate lip-sync**.
- Browser SpeechSynthesis voices differ by operating system and installed voices. The prototype cannot guarantee a specific cute voice on every device.
- The character is procedural geometry, not a production-ready rigged GLB/VRM asset.
- This prototype does not connect to the Follow Track AI endpoint or microphone input.
- No production UI or existing conversation flow has been changed.

## Production implementation recommendation

1. Select and verify a chibi model with a humanoid rig plus facial blend shapes/visemes. A model being labelled “rigged” is not enough for lip-sync.
2. Evaluate TalkingHead (MIT) only with a compatible model. Its documented avatar requirements include a Mixamo-compatible rig and ARKit/Oculus viseme blend shapes.
3. Evaluate HeadTTS/Kokoro for browser-side English speech and viseme timestamps. Test actual model download size, WebGPU support, memory use and voice quality on target devices.
4. Build a small adapter from the existing learning-guide states to a typed character state contract: idle, greeting, listening, thinking, speaking, happy, encouraging and goodbye.
5. Integrate behind a feature flag only after visual, accessibility, performance and browser compatibility tests pass.

## Free-resource licensing notes

- Three.js is MIT licensed.
- TalkingHead is MIT licensed.
- Candidate chibi assets must be checked individually before shipping. For example, the Vinish.dev chibi pack is published under CC BY 4.0 (attribution required), while the Mint chibi pages state CC0. Confirm the actual downloaded asset metadata and license at the time of adoption.
- HeadTTS/Kokoro model and code licenses must be checked separately before bundling or redistributing model weights.

## References

- https://threejs.org/
- https://github.com/met4citizen/TalkingHead
- https://github.com/met4citizen/HeadTTS
- https://vinish.dev/free-3d-models/chibi-characters
- https://mint.gg/free-3d-models/collection/anime-and-chibi-characters
