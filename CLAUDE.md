# LondonVice: notes for whoever works on this next

An original PC game prototype: about one square kilometre of real Soho that can
be driven, walked, ridden and flown, for Mac, Windows and Linux. The owner's decisions
are in `GAME_BRIEF.md`; read it before changing how anything looks or feels.
`README.md` says how to run, test and build.

## Rules that do not change

- It is an original game: own title, characters, story, missions, look, sound
  and music, with all code written from scratch.
- Other games are references for feel only. Never copy their vehicles, names,
  maps, missions, HUD, sounds or art, and never use leaked or extracted game
  files, handling data included. If an idea lands too close to an existing game,
  say so and suggest something new.
- Real street names and building shapes, invented brands. Shops, vehicles,
  badges, adverts and transport signs are made up. The map build strips shop
  and venue names; keep it that way.
- Google Maps, Street View and Google 3D tiles are never a source.
- Any third-party asset needs a licence that allows commercial use, and a row in
  `CREDITS.md` before it is used.
- The repository is public. Nothing personal goes into it: no serial numbers,
  email addresses, machine names or home-folder paths.

## Order of work

1. Map. 2. Car. 3. Motorbike. 4. Skyline ring, then helicopter. 5. The Run, then
light traffic. Stop after each vehicle and let the owner try it. Do not start
the next vehicle until they say the last one feels right.

Going about on foot and three test weapons came in ahead of the motorbike, at
the owner's request, while the car waits for its verdict. That is walking,
running, getting in and out, and shooting at targets. Anyone to fight, cover,
being hurt and story missions still wait for later.

## How it is built

- Godot 4.8, typed GDScript, Forward+, Jolt physics at 120 Hz with physics
  interpolation. Check the 4.8 documentation rather than relying on memory.
- Vehicles are our own physics on `RigidBody3D`; Godot's `VehicleBody3D` is not
  used.
- Scripts are loaded with `const Name := preload("res://...")`. There is no
  `class_name` anywhere, so several Godot processes can work on the project at
  once without fighting over the class cache.
- One input layer (`src/core/inputs.gd`) serves every vehicle, and every control
  can be rebound. Each control has three sets of bindings: keys, controller, and
  a third for controllers the system has no layout for. The first two go through
  the engine's input map. The third is read by the game itself and is empty until
  the player sets it by pressing, so a pedal or a flight stick at rest can never
  hold a control down. `src/core/pads.gd` says which family a controller belongs
  to (PlayStation 3, 4 or 5, Xbox 360, Xbox, Nintendo, other) from its USB ids
  and its name, and so what its buttons are called on screen. The ids are looked
  up in `src/core/pad_ids.gd`, which `tools/pads/make_ids.py` makes from the
  controller list in SDL (zlib licence, credited in `CREDITS.md`): never edit it
  by hand. Buttons are bound by where they sit, never by the letter printed on
  them. The system can report a controller's serial number: never read, store,
  log or show it. The menus go through the same layer. Godot's own `ui_accept`
  and `ui_cancel` have keys and no controller button, so `MENU_INPUTS` gives
  them the bottom button and the right one; without it a menu can be moved
  through with a controller and never used. A control that is only down or up
  needs a firmer pull of a trigger or push of a stick than one read by how far
  it goes (`BY_HOW_FAR`), so a finger resting on a trigger does not fire.
- Choosing a weapon (`src/ui/weapon_selector.gd`) is held, pointed and let go,
  as players expect, and drawn as our own thing: a compass card with a plate for
  each weapon, its picture cut from that weapon's own model. Another game's
  wheel is a reference for how it works and never for how it looks or sounds.
  The world slows while it is up (`Engine.time_scale`); the number of physics
  ticks a second does not change, so anything timed against the player's hands
  is counted in ticks, and anything drawn divides its delta by the time scale.
- Handling numbers live in one JSON file per vehicle under `handling/`, described
  by a schema (`src/vehicles/car_schema.gd`) that also feeds the in-game panel.
- All sound is generated in code (`src/audio/sound_bank.gd`). No recordings.
- Vehicle models are our own designs, and each is built by a script, not by
  hand: `tools/blender/warden.py` makes the player's car (Blender 5.2, which
  installs as `pip install bpy==5.2.5` on Python 3.13) and writes it to
  `assets/vehicles/warden/`. `src/vehicles/model_kit.gd` loads a model by its
  node and material names and draws it with the same paint shader as every
  other vehicle. Godot's importer reads the end of a node's name as a hint
  (`_wheel`, `_col`, `_rigid`, `_vehicle`, `_noimp` and others), so name parts
  with that in mind: the steering wheel is called `steering` for that reason.
  A Blender file remembers the home folder of whoever saved it; the script
  blanks that before saving, and it must keep doing so.
- Parked and cordon vehicles are still simple shapes built in code
  (`src/vehicles/body_kit.gd`) until modelled ones replace them.
- On foot the body is a `CharacterBody3D` (`src/foot/walker.gd`) with its numbers
  in `handling/foot.json`. What is seen is our own model, built by
  `tools/blender/figure.py` into `assets/characters/pilot/`, and posed in code
  every frame by `src/foot/figure.gd`: there are no animation files. Feet are
  held to the ground where they land and the hands are put on the weapon
  wherever it points, so a change to the walker, a weapon's hold or the model
  shows up as a pose, not as a clip to redo.
- The three test weapons are our own designs with invented names, built by
  `tools/blender/weapons.py` into `assets/weapons/`, one handling file each
  (`handling/pistol.json`, `rifle.json`, `shotgun.json`). They match the size,
  capacity and behaviour of their kind and nothing else: no real maker's name,
  marking or outline. `src/weapons/arsenal.gd` says where a weapon is held,
  `ballistics.gd` flies each bullet with drop and drag, and the model's own
  marked points (muzzle, sights, grips, magazine) are what the hands and the
  shots use.

### The world frame

X is east, Y is up, Z is south (north is -Z), in metres, with the origin at
British National Grid (529490, 180980). A compass heading is degrees clockwise
from north; a transform facing that way is `Basis(Vector3.UP, -deg_to_rad(heading))`.
Physics layers: 1 world, 2 props, 3 vehicles, 4 triggers, 5 people, 6 targets.
Static colliders carry `set_meta("surface", ...)`, which the tyres read for grip
and bullets read for the mark they leave.

### Map data

`map_data/` is third-party data under its own licences and stays apart from the
code: downloads in `raw/`, what the game loads in `built/`. `tools/map/build_map.sh`
rebuilds it; `map_data/README.md` has the detail. The ground and the building
heights come from the Environment Agency's 1 m LiDAR survey (the 2022
composite, tiles TQ28SE and TQ38SW). The cut-to-size service refuses every
request, so `tools/map/fetch.py` takes the whole tiles from the survey download
page into `map_data/cache/`, and only the two small files cut from them are
committed. Three things about it to keep in mind:

- The survey's ground is only believed on open ground that joins a street.
  Under buildings it is a guess, with pits 13 m deep, and is filled in from the
  streets round about (`tools/map/lidar.py`).
- The ground is exactly two flat triangles per 8 m cell. The ground mesh, the
  road paint and every height in the data files are cut from the same
  triangles; anything new laid on the ground has to be too, or it sinks or
  floats by centimetres.
- Soho is not flat: about 27 m above sea level along Oxford Street, 21 m at
  Piccadilly Circus. Centre Point comes out at 113.5 m to its main roof (the
  published 117 m is to the very top). Things placed in the world find the
  ground under them; never assume y = 0.

## Checking work

The handling cannot be felt from a terminal, so it is measured. After any change
to handling, physics or the map, run all of these (commands in `README.md`):

- `tests/run_tests.tscn`: every target in `tests/handling_targets.json`, in four
  suites: `car`, `foot` (the walker), `weapons` and `figure` (the posed body:
  feet that do not slide, hands that stay on the weapon). Once the motorbike
  and helicopter exist they are tested in the same run, so tuning one cannot
  quietly break another.
- `tests/drive_route.tscn`, main roads and back streets: Oxford Circus to
  Cambridge Circus with no fall-through, no snag and no knock.
- `tests/probe_world.tscn`: what stands in Soho, each thing measured against the
  ground found under it, so it holds on flat ground and on real ground alike.
  Parked vehicles asleep on their wheels, patrol cars on theirs and no two in one
  place, every road out taped off with its posts on the ground, the range's
  targets standing in Argyll Street. It ends `WORLD OK` or says what is wrong.
- `tests/check_model.tscn`: the car model against the handling file. Wheels
  where the physics has them, lamps on both sides, arches that clear the tyres.
  Run it after changing the model, the wheel size, wheelbase, track,
  suspension travel or steering lock.
- `tests/check_sound.tscn`: after any change to the sound.
- `tests/check_controls.tscn`: the game played through real key, mouse and
  controller presses. The suites above set what the body is asked to do
  directly, so only this one finds a control that reaches nothing. On foot with
  keys and mouse first; then, with a DualShock 4 and again with a DualSense, the
  car driven, the pause menu and the controls page worked and the on-foot part
  walked. It also describes a controller of each family to the game as the
  system would, plugs them in and pulls them out, chooses weapons with the
  selector, sets up a controller the system does not recognise, tries each
  layout and reads bindings saved by earlier releases. It keeps its bindings in
  a file of its own, never the player's. Run it after any change to the input
  layer, the player, the bindings, the selector, the pause menu or the controls
  page.
- `tests/shots.tscn`: screenshots from street level and above. Look at them, and
  compare the top-down atlas with OpenStreetMap. Plans `car` and `lamps` show
  the car and every lamp close up. On foot: `figure` (walk, jog and sprint a
  stride at a time), `moves`, `settle` (stopping and turning), `weapons` (each
  one carried, aimed, fired and reloaded from every side), `range` and `foot`.
  A pose can measure right and still look wrong, so look. Plan `selector` is
  the weapon selector with a controller and with keys, and `menu` includes the
  controls page as it reads for each kind of controller.

Frame rate cannot be measured on a machine without a graphics card. The game has
its own test (pause menu, *Measure the frame rate*) for the owner's machines.

## Commits and releases

- Author is `Fid <fid_kk@proton.me>`; set it before the first commit in any
  fresh checkout.
- Commit messages are an imperative first line and a short prose body. No model
  names, AI attribution trailers, session links or tooling identifiers in
  commits, release text, code or any file in the repository.
- Work happens on the assigned working branch. Every push to `main` is a release:
  fast-forward `main` onto finished, verified work, then give the owner the
  release-tag text. Never push tags or create GitHub releases; the owner does
  that by hand.
- Versions count up as `v1.0`, `v1.1` ... `v1.9`, `v1.10`. In the same push, add
  the line to the ledger below and set `config/version` in `project.godot` to the
  new number, so a build can say which release it is.

### The prompt archive

`prompt text/` holds the records for the version currently in service - nothing
else. Shipping version N replaces the folder's contents wholesale, in the same
push that releases the version: remove the previous version's folder(s) and add
`prompt text/N/` containing `input.txt` (the prompt, byte for byte),
`output.txt` (the reply that shipped it, byte for byte), `ai model.txt` (three
lines: maker, model family, model, as the owner directs) and every input image
and file the owner provided, each under its own name. The files are
owner-supplied records: never edit, reformat, trim or regenerate them.

### Release ledger

| Version | Date | Prompt | Title |
| --- | --- | --- | --- |
| v1.0 | 2026-12-26 | 1 | Soho on four wheels, ready to drive |
| v1.1 | 2026-12-27 | 1 | The Warden gets a body of its own |
| v1.2 | 2026-12-30 | 2 | Out of the car and onto the range |
| v1.3 | 2026-12-31 | 3 | Soho gets its real hills and rooftops |
| v1.4 | 2026-12-31 | 4 | Any controller in hand, and a weapon compass |
| v1.5 | 2026-12-31 | 5 | Menus you can work from the controller |
