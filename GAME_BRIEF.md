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
- **Build:** Godot 4.8, typed GDScript, Jolt, our own physics on RigidBody3D, one handling file per vehicle, a live debug panel, controls as specified. Order: map, car, bike, skyline and helicopter, The Run, light traffic, stopping for your verdict after each vehicle.

## Waits for later

On-foot play, combat, story, police and the heat system, pedestrians, the river core and boats, interiors, voice, music, crumpling damage, the lead's name and backstory, a signed Mac build, the real title.

## How we'll know it worked

- You drive and ride from Oxford Circus to Cambridge Circus without falling through or snagging, and the top-down view matches OpenStreetMap.
- The helicopter takes off from a street, hovers hands-off for ten seconds and lands on a marked roof.
- Everything works on the DualSense and on keyboard and mouse.
- It runs from the Mac app (tested first), the Windows .exe, the Linux build and the editor.
- It holds 60 fps at 1080p on the Apple Silicon MacBook Pro and the RTX 4070 laptop, with 30 fps the accepted floor, measured by a built-in benchmark on your machines.
- Measured handling holds after every change. Starting targets, dry / wet: car 0 to 60 mph in 6.5 s, stops from 60 in 37 m / 52 m, corners at 0.9 g / 0.65 g; bike 0 to 60 in 4.5 s; helicopter drifts under 1 m in a ten-second hands-off hover.
- Each vehicle passes only when you say it feels right.

## Flags

- True-scale real London was The Getaway's hook in 2002. Ours adds surveyed heights, today's city and flying, but the map alone won't set the full game apart.
- The corner map and heat system are common ideas shown our own way: no radar with bars, no row of stars.
- If the LiDAR service refuses, heights use floor count × 3.5 m until tile TQ28SE arrives. The Mac build is unsigned, so macOS asks you to allow it once.
