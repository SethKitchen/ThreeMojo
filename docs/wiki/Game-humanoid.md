# Game humanoid

A game humanoid is one person's skin on a skeleton, ready to animate. Build it once, bake it to a glTF file, and load the file in the game. It draws at more than 24 frames a second.

For engineering use and representation limits, see [Humanoid fidelity](Humanoid-fidelity).

```mojo
from extensions.humanoid.rig.clips import walk_clip
from extensions.humanoid.rig.game import add_game_humanoid

var person = add_game_humanoid(scene, assets, root, spec, 10000)
var mixer = AnimationMixer()
var walk = mixer.add(AnimationAction(walk_clip(person.bones, person.rig)))
mixer.action(walk).play()
```

Each frame, call `mixer.update(scene, delta)`, then `scene.update()`, then render. The renderer's skinning moves the skin with the bones. See [Skinning](Skinning) and [Animation](Animation).

## The skeleton

The rig has nineteen joints. Each joint is a bone, a scene node named as a glTF humanoid names it, as `"hips"` or `"rightShin"`.

| Joints | Where they stand |
|---|---|
| `HIPS` | The pelvis frame's origin, between the hip joints. It is the root. |
| `SPINE`, `CHEST` | A third and two thirds of the way from the hips to the neck. |
| `NECK`, `HEAD` | The seventh cervical vertebra and the atlas, where the skull nods. |
| `*_UPPER_ARM`, `*_FOREARM`, `*_HAND` | The arm frame's shoulder, elbow and wrist. |
| `*_THIGH`, `*_SHIN`, `*_FOOT` | The femoral head, the knee's joint line and the tibial plafond. |
| `*_TOES` | The ball of the foot: seven tenths of the way from the ankle to the toes' tip. |

`humanoid_rig(spec, skin)` places the joints from the anatomy. The skin marks the crown, the fingertips and the toes' tip. The joints stand where a genome puts them, so a rig fits every body.

## The skin and its weights

`add_game_humanoid` builds three skinned meshes on one skeleton: the body's skin and each hand's. The eyes and the scalp's hair hang from the head's bone, so they turn with it. With `guides`, it grows strands of hair as well. With none, the hair's shell takes the shape of `hair_style`. A bob falls to the jaw, a ponytail hangs from its tie, and a bun stands on the crown. See [Head](Head#a-shell-drawn-alone).

With `cards`, it grows that many guide strands in the shape of `hair_style` and draws each as a card of fibers over a thin shell. A beard grows a quarter as many cards over its own shell. A crowd can wear cards: a head of 700 cards costs about 22,000 triangles to draw. With `guides`, it grows strands of hair as well. Strands cost far more to draw: each segment is a quad and two round caps. See [Hair cards](Head#hair-cards).

`GameHairMotion` moves the strands and the cards as the person moves. Call `update` once a frame, after the scene is updated. The hair lags as the head starts, swings as it stops, and falls toward the ground as the head bows. A groom that a hood or a helmet hides is not moved.

A groom whose head is farther than `reach` from the camera is not moved either. The default is 15 m. It rides its head as it last lay, and its sway is too small to see there. When it comes near again it swings on from where it lay.

`move_hair(motions, scene, assets, people, lights, eye, ambient, wind, workers)` moves a crowd's hair. It works in three steps:

1. Each motion carries its grooms through their heads' moves, as `prepare` does.
2. The grooms that show and lie within reach step and are lit at once, a run of grooms on each thread, as `advance` does.
3. Their meshes go to the store, as `publish` does.

The hair moves as each person's own `update` moves it.

```mojo
var person = add_game_humanoid(scene, assets, root, spec, 20000, cards=700)
var motion = GameHairMotion(scene, person, spec)
# Each frame:
mixer.update(scene, step)
scene.update()
motion.update(scene, assets, person, lights, eye, ambient, wind)
```

With `beard`, the face grows facial hair: a mustache, a goatee, a short or full beard, a chin strap or mutton chops. See [Facial hair](Head#facial-hair). The beard hangs from the head's bone with the hair, in the hair's material, and `person.beard` names its node. It takes 3 % of the triangle budget, and 32 triangles at least, from the body's share.

The game recipe's revision is `v2`, since the skin, the hair and the neck seam changed. A bearded build also records the beard. A hood or a helmet hides the beard with the hair. On a face with facial animation, the beard rides the face's blend shapes, so it follows the jaw: see [Audio-aligned facial animation](#audio-aligned-facial-animation).

`skin_weights` binds a skin to the bones. It measures distance over the skin, not through the air. So a part is turned only by the bones it joins through the skin.

Positions must be finite. Welding multiplies each coordinate by `1e5` in
Float32 and truncates toward zero. The product must be at least `Int.min`
and less than `-Int.min` (from `-2^63` inclusive to `2^63` exclusive).
`skin_weights` raises an error before it changes any skin attribute if a
position is outside this domain. Hash products wrap modulo `2^64`; hash
collisions do not join distinct grid positions. Ordinary anatomical
positions keep the same welds and triangle neighbors.

1. Each bone takes the vertices beside its middle that lie nearest it, in the bone's own thicknesses. A chest is thicker than an upper arm, so it keeps the ribs' side.
2. A bone keeps only its largest patch of these. A patch apart from it lies on another part, as the thigh beside a hanging hand.
3. From each patch, the nearness spreads along the triangles' edges.
4. A vertex weighs each bone by the inverse fourth power of that distance plus 3 cm. The four heaviest bones keep their weights, which add up to one.

A limb's bones never turn the far side of the midline. Each hand is turned only by its own forearm and hand. The body's skin is not turned by the hands, whose own meshes draw them.

The thighs touch, so the skin over them is one surface. For a game the body's skin is meshed with a slot between the legs, about 3 cm wide and rounded. `body_skin_mesh(..., parted=)` cuts it. `part_legs` then gives each leg its own triangles below the crotch.

A hanging arm lies against the side and the hip, and the skin can join them there. Weighed over that joined skin, the inside of the arm followed the trunk, and the hip followed the arm. An arm that swung out then tore open and stretched a web of skin and cloth to the hip. So `part_arms` parts each arm before the skin is weighed:

1. Each vertex goes to the bone it lies nearest through the air, in that bone's own thicknesses. The upper arm is thin, so the side of the chest that an arm hangs against can lie nearer it. Some vertices that an arm's bone wins lie nearer the midline than the bone and face away from it. These lie on the side of the chest, so they go to the nearest bone not of an arm.
2. A triangle that joins an arm's vertex to a vertex of the trunk or a leg is dropped. This applies to a forearm or a hand at any height. It applies to an upper arm when the other vertex lies below the armpit, 4 cm under the shoulder joint on the template. The skin over the shoulder stays joined.
3. `close_holes` closes the hole this opens. The slit's hole runs down the arm and back up the trunk, so one fan would join them again. The hole's edge is cut into a run on the arm and a run on the trunk, and each run is closed alone. Each gets a fan of triangles round a new vertex at its middle, which takes the mean of the run's attributes. The edge from a run's last vertex back to its first stays open.

The skin is then weighed, so no weight passes over the slit. Over the skin, an arm's weight still spreads round the shoulder and down the side of the chest. So `keep_arms_off` then takes the arms' weights off each vertex below the armpit that step 1 gave to the trunk or a leg. The garments over the side of the chest then stay on it as an arm rises.

A vertex whose every neighbor step 1 gives to one arm keeps that arm's weights. The middle of the fan that closes a long slit on an arm can lie nearer the hip than the arm through the air. If the hip kept that vertex, the fan stayed at the hip as the arm rose. It then stretched a sheet of skin and cloth from the arm to the hip.

## The clips

`extensions.humanoid.rig.clips` makes five clips for any rig. Each samples a pose 30 times a second. A pose is each joint's flexion, twist and lean, and how far the hips move.

| Clip | Length | The motion |
|---|---|---|
| `idle_clip` | 4 s, loops | Breathing, a slow shift of the weight, and a glance to each side. |
| `walk_clip` | 1.1 s, loops | A stride: the hip from 26 degrees forward to 10 back, the knee to 60 in the swing, a push off the ankle, the arms against the legs. |
| `run_clip` | 0.7 s, loops | A stride with a flight, the arms bent and pumping, the trunk leaning. |
| `jump_clip` | 1.4 s, once | A crouch, a spring with the arms thrown up, a tuck, and a landing on bent knees. |
| `wave_clip` | 2 s, loops | The right arm raised and the hand waving. |

The angles follow the joint ranges of an ordinary gait (Winter 1991). The clips move in place: a game moves the humanoid's root node itself. `clip_from_poses` makes a clip from any poses. For clips from Mixamo, see [Mixamo animations](Mixamo-animations).

## Baking and speed

Build the humanoid once and bake it with `write_sealed_bake(path, scene, assets, record, animations=clips)`. The record is the `humanoid_provenance` of the build. A game loads the file with `read_gltf`, which returns the clips by name. The game must then call `require_sealed_bake` on the loaded scene. It refuses a stale recipe or edited geometry. See [Humanoid fidelity](Humanoid-fidelity).

| Step | Time |
|---|---|
| Build at 10,000 triangles | 5.6 s |
| Bake to `.glb` | 5 ms |
| Load the `.glb` | 12 ms |
| Animate and draw one frame, 640 by 360 | 31 ms: 32 frames a second |

These were measured on four cores.

With a budget, the hair's shell and the hands are meshed at about ten times their shares of it. `budget_detail` chooses the detail, and never above `hair_detail` or `hand_detail`. Finer, the decimation throws the rest away, and the meshing and the decimation cost more for nothing. At 16,000 triangles the shell's share is 1,920. So it is meshed at detail 15, about 21,000 triangles, not at 32, about 96,000.

`beard_detail` chooses a beard's detail: 28 with no budget, and 12 with one, because the decimation throws most of a finer mesh away. The decimation must not pinch a thin part, so on a short beard or a chin strap it stops above the budget. When it keeps more than twice the budget, `beard_stalls` says so, and the beard is meshed again at detail 20.

A game humanoid grows no stubble mesh. At any game detail, a shell 1.5 mm deep zigzags in and out of the skin, and only torn shards stand out of it. `shade_stubble` darkens the skin's colors in stubble's zone instead, by `STUBBLE_SHADE`, half, fading over 0.8 template cm at the zone's edge. On a face that speaks it shades the scanned face, and else the body's skin. On four cores a full beard now takes 0.15 s to mesh and decimate, not 0.9 s.

The body's skin, each hand's and the hair's shell are decimated at once, one on each thread, with `budget_all`. Each decimation is the same as before, so the meshes are too. On a shared four-core machine a build at 24,000 triangles fell from 3.3 s to 2.5 s.

`triangles` sets the skin's budget. The body's skin takes 76 % of it, the hair's shell 12 % and each hand 6 %. A decimated skin keeps its colors: each vertex takes those of the nearest vertex of the full skin. At 20,000 triangles a frame takes 52 ms. A material with textures and light through thin skin costs about twice the time of the default Phong.

A decimated skin keeps the normals of the full skin too, so it shades as the full skin does. The body, the head and the hands then shade alike across their seams. A vertex keeps its own normal where the nearest full vertex faces more than 60° away, as across the gap between the lips. The hair's shell keeps the normals the simplifier makes.

The hair's shell is drawn in a Phong material with a map of strands, six times round the head and twice down it.

The shell's highlight is broad: its shininess is `GAME_HAIR_SHININESS`, 8. The game renderer lights each vertex. A sharper highlight lit a whole triangle of the decimated shell, a bright wedge on the crown. Its texture coordinates run down the hair, so the strands do too. Decimation moves the shell's vertices but keeps their coordinates, which bent the strands into zigzags. So `reproject_uvs` lays the coordinates again where the vertices end up, and the strands stay straight.

The hair's shell keeps only its outer face. Its inner face lies 0.8 mm under the scalp, so the skin always hides it. With `outer_only=True`, `head_hair_from_dimensions` drops each triangle whose three corners lie more than 0.4 mm under the skin. That is about 40 % of the shell's triangles. So the hair's whole budget goes to the face that shows, and the decimation has less to do.

A shell thinner than two cells of its mesh breaks into patches, because the mesher cannot close it. So `head_hair_from_dimensions` meshes the shell at least 2.2 cells deep. At `hair_detail` 32 a cell is about 2.3 mm, and only hair cropped very close is cut thicker than its genome asks.

## Example

`examples/game_humanoid.mojo` bakes `out/humanoid.glb` once, then loads it and plays idle, walk, run, jump and wave, each fading into the next. It writes `out/game_humanoid.png` and prints the frame rate.

```bash
.venv/bin/mojo run --num-threads 1 -I . examples/game_humanoid.mojo
```

## Audio-aligned facial animation

Set `facial_animation=True` to keep the original facial skin and mouth under
HEAD. This opt-in path adds a `GameFace` binding in `person.face`.
It uses strict total-mesh budgets and preserves facial targets through LOD
and glTF bake/load. Low budgets are refused before the scene changes.
See [Audio-aligned game faces](Audio-aligned-game-faces) for the input,
transport, correspondence, license and unsupported-combination contracts.
The timing and speed measurements above describe the default static-face path.

The preserved face is about 42,000 triangles, too many for a crowd. Set
`face_stand_in` to the triangles of a still copy of the face. The still face
is the preserved face decimated, without its blend shapes. The budget then
counts the still face in place of the preserved face, teeth and gums. It
leaves the eyes out, as a budget without facial animation does.

`GameHumanoid.show_face(scene, near)` shows the preserved parts near the
camera, and the still face in their place at a distance. The preserved parts
show first. `dress` also cuts its garments from the still face, so a hood or
a helmet closes over a speaking head.

`GameFace.apply` checks every vertex of every target before it changes a
mesh. That costs too much for each frame of a game. Check the face once with
`validate`, and then call `GameFace.animate` each frame. It checks only the
weights.

A beard on a face with facial animation takes one relative target for each of the face's. `ride_face` gives each beard vertex the offsets of the nearest face vertex. It also moves the vertex out along that face vertex's normal, to stand 3 mm off the skin on the template. So the preserved face does not show through. `GameHumanoid.move_face` sets the face's weights and the beard's together.

A decimated hair shell lies flat between its vertices, but the preserved
scalp under it is not decimated. With facial animation, the shell therefore
stands 6 mm off the scalp on the template, so the scalp does not show
through the crown.
