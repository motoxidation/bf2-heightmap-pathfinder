# bf2-heightmap-pathfinder

Digs the ground out of a Battlefield 2 level and finds a way across it that a car or a tank can
actually drive. x86-64 assembly, Linux, no libc, and its own unzip, because why not.

Why? alger kept driving the jeep into the lagoon. This one's for him.

- `hgt-dig` opens a level's `server.zip`, pulls out the heightmap and writes a small `.hgt` file
- `alger-drive` loads that, works out where you can drive, and finds a route from a to b

## build

```
make
```

You need `nasm` and `ld`. That's it.

## try it on Bake Island

```
./hgt-dig sample/bake_island/server.zip bake.hgt --water 20
./alger-drive bake.hgt --from 120,330 --to -270,60 --map
```

Bake Island is made up, it's not from the game. It's a croissant (it's called Bake Island, what
did you expect) with a lagoon in the middle, the oven (a big rock with cliffs all round and one ramp
up the north side), a gap between the two tips you can't drive across, and alger's rock out on its
own in the corner. Try `--to -400,-360` to see what happens when alger wants to go home.

```
route for alger, 2 waypoints, 553.2 m
    120.0    330.0  start
   -270.0    206.0
   -270.0     62.0  there
```

![bake island](docs/bake_island.png)

That's `--ppm`: blue is water, brown is too steep, the darker green along the edges is drivable
but avoided, yellow is alger.

## a real level

```
./hgt-dig "<bf2>/mods/bf2/Levels/Wake_Island_2007/server.zip" wake.hgt --water 82
./alger-drive wake.hgt --map
```

The sea level isn't in `server.zip`, so you tell it. Wake's is about 82. For other maps, guess
until the beaches in `--map` look right.

| hgt-dig | what |
|---|---|
| `<server.zip> <out.hgt>` | the level's zip and where the `.hgt` goes |
| `--water m` | sea level in meters, default 0 |

| alger-drive | what |
|---|---|
| `<map.hgt>` | from hgt-dig |
| `--from x,z --to x,z` | game meters, x east, z north, 0,0 is the middle of the map |
| `--map` | draw it in the terminal. you get this anyway with no `--from`/`--to` and no `--ppm` |
| `--ppm file` | draw it as a picture, one pixel per 4 m |
| `--water m` | override the sea level in the `.hgt` |
| `--max-nodes n` | give up after looking at n cells. default is the whole map |

## how it decides

- the map is cut into 4 m cells. A cell is out if it's water (or less than 0.8 m above it), or if
  the ground 4 m away in any direction is more than 3.6 m higher or lower (a slope of 0.9). That's
  about as steep as a jeep or a tank will go
- cells next to one that's out cost three times as much, so routes keep away from cliffs and
  beaches but still use a narrow strip when there's nothing else
- a*, 8 directions, never cutting a corner between two blocked cells. The estimate is 1.3 times
  the straight line distance, a bit greedy, a lot quicker
- if where you want to go isn't drivable, it goes to the nearest spot that is, up to 160 m away
- then the zig-zag gets pulled tight: from each point it jumps to the furthest later point it can
  reach in a clear straight line

It only knows the ground. Houses, walls, sandbags and bridges are objects on top of the terrain,
and alger-drive has never heard of them. So now and then it'll send alger straight through a
house. Honestly, so would he.

## the files

`.hgt`, little endian:

```
0   "BF2H"
4   u32   samples per side (n)
8   f64   meters between samples
16  f64   meters per height unit
24  f64   sea level, meters
32  n*n   u16 heights, rows south to north, columns west to east
```

The zip reader does stored and deflate entries and nothing else. No zip64, no encryption. bf2
doesn't use them either. File names match without case and without folders.
