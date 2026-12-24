# Mouse Companion Lab

Open the interactive preview at:

`/prototypes/mouse-companion/`

## Preview steps
1. Open the page in the Vercel preview deployment for this branch.
2. Select the supplied `follow-track-mouse.glb` file from the mouse model upload ZIP.
3. Use the state controls to test idle, greeting, listening, thinking, happy, confused, concerned, celebrating, speaking and sleepy states.
4. Use **Speak line** to test the browser's English speech synthesis.

The GLB is loaded locally in the browser from the file picker. It is not uploaded to an application server.

## Important model limitation
The supplied GLB is one static mesh with no skeleton, animation clips or facial morph targets. The preview adds procedural body movement, eye blink overlays, mouth movement overlays and a separate waving-hand gesture prop. These are a visual prototype layer; they do not deform the original mesh. A production-quality character needs the same mouse mesh rigged in Blender (or another DCC tool) with head/arm bones, eyelid and jaw controls, blink/smile morph targets and visemes.

The learning-guide runtime integration expects the model at `assets/models/follow-track-mouse.glb`. The original binary is not committed by this text-only change; add it to that path before enabling the model in the production learning-guide flow.
