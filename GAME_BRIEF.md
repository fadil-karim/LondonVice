# LondonVice: game brief

Agreed by interview, 25 December 2026. "LondonVice" is a codename: it echoes Vice City and Miami Vice, so it changes before anything ships.

## The full game

A crime game in present-day London at true scale, built from open map data. You play a grounded police helicopter pilot who knows how London hunts a car from above and now works for the other side. The feeling is getting away clean: nerves, not firepower. The tone is dry and deadpan. The map has two sizes: wheels get a detailed core from Soho to the Thames and over the bridges to the South Bank (about 3 km²), and the helicopter gets all of central London as plain blocks. The screen stays quiet: a street-atlas corner map, street names as you turn into them, a slim instrument strip in the air. Police react to how you drive, and heat climbs in stages but sticks to the number plate, so swapping vehicles unseen is how you lose it.

## In this slice

- **Map:** about 1 km² of Soho with real street names, real footprints and LiDAR heights; shop names stripped and all brands invented. The four boundary roads get the most care. A police cordon closes the exits. A 2 km skyline ring, Thames included, turns the helicopter back gently.
- **Look:** grey weekday afternoon, dry, rain on a switch. Clean illustrated realism with generated windows and road markings, no downloaded textures. Our own parked vehicles line the kerbs.
- **Car:** ex-police pursuit saloon, rear-drive, about 1,700 kg, switchable to front-drive.
- **Motorbike:** supermoto, about 150 kg, leaning to 50° dry and 38° wet. You come off only for a real hit, a slide past the limit or a looped wheelie; one button puts you back on.
- **Helicopter:** compact twin, shrouded tail, about 2.5 tonnes, 10 m rotor. Lands on streets and on six to eight marked roofs, Centre Point the hard one.
- **Damage:** builds up over a run (pull to one side, brake fade, a twitchier helicopter). Nothing stops dead; one button repairs.
- **The Run:** Oxford Circus to Cambridge Circus, any route, any vehicle, against the clock and your own ghost.
- **Screen and sound:** low chase camera, atlas corner map, street-name plates, helicopter strip. Engine, tyre and rotor sound generated in code; no music.
- **On foot (added 30 December 2026):** you can get out of the car, walk, jog, sprint and jump, and get back in. Three test weapons to try at a firing range, our own designs with invented names: the Arlberg P9, a 9 mm service pistol; the Volkhov 762, a 7.62 mm assault rifle; the Corvara S12, a 12-bore semi-automatic shotgun. Bullets fly and drop, leave marks and knock steel plates down. The body is our own model, posed in code rather than from animation files.
- **Controls (added 31 December 2026):** you asked for the controls of the game this one is measured against, weapon wheel included, and for every common controller to work. The layout now follows the one players of that game are reported to have, wherever we have the same thing to do: on foot, click the left stick to sprint, bottom button to jump, left shoulder tapped to draw or put away and held to choose a weapon; in the car it already matched. Two more layouts sit beside it, Classic and Left-handed, and every control can still be changed. Choosing a weapon works the way players expect (hold, point, let go, with the world slowed) and looks like ours: a compass card drawn in the same hand as the corner map, with a paper plate for each weapon. PlayStation pads from the DualShock 3 through the DualShock 4 to the DualSense, Xbox 360 and later, Nintendo's, pads other makers build for those consoles and the usual PC pads are recognised and named on screen as they are in your hands. Anything else with buttons and sticks can be set up by pressing. You then named the DualShock 4 and the PS5 pad as the two that have to work. Both were already recognised; driving, walking and working the menus with each of them in the checks found that no controller button chose anything or went back in the menus, which is put right (bottom button chooses, right one goes back), and a finger resting on a trigger no longer aims or fires.
- **Build:** Godot 4.8, typed GDScript, Jolt, our own physics on RigidBody3D, one handling file per vehicle, a live debug panel, controls as specified. Order: map, car, bike, skyline and helicopter, The Run, light traffic, stopping for your verdict after each vehicle. On foot and the test weapons came in early, at your request, while the car waits for its verdict; the bike still does not start until the car feels right.

## Waits for later

Anyone to fight: enemies, cover, hand-to-hand, being hurt. Story, police and the heat system, pedestrians, the river core and boats, interiors, voice, music, crumpling damage, the lead's name and backstory, a signed Mac build, the real title.

## How we'll know it worked

- You drive and ride from Oxford Circus to Cambridge Circus without falling through or snagging, and the top-down view matches OpenStreetMap.
- The helicopter takes off from a street, hovers hands-off for ten seconds and lands on a marked roof.
- Everything works on the DualSense, the DualShock 4 and on keyboard and mouse.
- It runs from the Mac app (tested first), the Windows .exe, the Linux build and the editor.
- It holds 60 fps at 1080p on the Apple Silicon MacBook Pro and the RTX 4070 laptop, with 30 fps the accepted floor, measured by a built-in benchmark on your machines.
- Measured handling holds after every change. Starting targets, dry / wet: car 0 to 60 mph in 6.5 s, stops from 60 in 37 m / 52 m, corners at 0.9 g / 0.65 g; bike 0 to 60 in 4.5 s; helicopter drifts under 1 m in a ten-second hands-off hover.
- On foot: walks at about 3.5 mph, jogs at 8 and sprints at 14.5; a foot on the ground stays where it came down; both hands stay on a weapon wherever it points. Each weapon holds what its kind holds (17 and one, 30 and one, seven and one), fires at its kind's rate and speed, and knocks a steel plate down.
- Each vehicle passes only when you say it feels right.

## Flags

- True-scale real London was The Getaway's hook in 2002. Ours adds surveyed heights, today's city and flying, but the map alone won't set the full game apart.
- The corner map and heat system are common ideas shown our own way: no radar with bars, no row of stars.
- You asked for another game's controls and its weapon wheel. Which button does what belongs to nobody, so the layout follows what players of that game are reported to have. The reports are guide sites', not checked against the game itself, and they disagree in places: about reload (the right face button in one, the right shoulder while aiming in another), so reload stays where ours was, on the right face button, and about whether sprinting takes one click of the stick or two, where ours takes one. Its wheel is part of its screen, which the rules above say not to copy: ours works the same way and is our own drawing, with our own pictures and sounds. Buttons for things we do not have yet (cover, crouching, hand-to-hand, a phone, a radio, shooting from the car) are left free.
- You asked for a pistol, a rifle and a shotgun like three real ones. Ours match those kinds in size, capacity and behaviour, which is public knowledge, but the shapes, names and markings are our own: invented brands are the rule for everything in the game, guns included.
- You asked whether this can run on an iPad (31 December 2026). It is not a target yet: the slice is for Mac, Windows and Linux, and nothing has been built or run on an iPad. What the engine's own documentation and source say: it exports to iPad as an Xcode project, which has to be built and signed on a Mac with an Apple ID; it needs an iPad with an A12 chip or newer on iPadOS 16; its advice there is the lighter Mobile renderer, which an iPad build would use unless told otherwise, and drawn with it on the build machine the streets and the car come out the same, with harder, darker shadows and without the soft shading in corners; a DualSense or DualShock 4 paired to the iPad is read through Apple's own controller support and would get its PlayStation names. The game has no touch controls, so with no controller or keyboard nothing could be pressed. It waits for your decision: which iPad, and controller only or touch controls as well.
- The LiDAR is in (release 1.3): the service refused the cut-to-size request, so the build takes the whole tiles TQ28SE and TQ38SW from the survey download page instead. Heights fall back to floor count × 3.5 m only where the survey has nothing. The Mac build is unsigned, so macOS asks you to allow it once.
