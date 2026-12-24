# Follow Track mouse companion asset

Place the supplied file here, with this exact name:

`assets/models/follow-track-mouse.glb`

The current branch's learning-guide renderer loads this local path instead of fetching the old external rabbit model. Keeping the model in the repository removes the third-party host and CORS dependency.

## Important: the supplied GLB is static

Inspection of the uploaded file found:
- 1 node and 1 mesh
- 1 primitive
- 289,631 vertices and 499,999 faces
- no skin / skeleton
- no animation clips
- no morph targets / blend shapes

The current integration can render the supplied model and add procedural whole-character idle, greeting, listening, thinking and speaking movement. It cannot independently blink the eyes, deform a smile, move the head separately or wave an existing arm because those parts are not rigged.

For production-quality expressions and a real arm wave, the GLB must first be rigged (or replaced with a properly rigged export of this same character). Recommended rig controls: head, neck, left/right upper arm, forearm, hand, eyelids, jaw/mouth, plus blink and smile morph targets. Keep the existing mesh and texture; do not redesign the character.

## Add the file

1. In the GitHub branch, create/open `assets/models/`.
2. Upload the original Pixabay GLB and name it `follow-track-mouse.glb`.
3. Keep the uploaded model's license/attribution details alongside the asset if Pixabay's download page requires them.
4. Run the app and verify the character loads in the learning-guide overlay.

The 24.5 MB source GLB is not duplicated in this text-only code commit. The user-supplied original file is the asset to upload.
