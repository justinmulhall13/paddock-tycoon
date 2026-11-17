# Emberfrost Island research

Background for the island map. The build spec is `docs/specs/island.md`; the design summary is the
"Emberfrost Island" section of `DESIGN.md`.

## Reports
- `world-audit.md`: everything in the game that assumed the old small, flat island.
- `driving-on-terrain.md`: driving on terrain. Key rules: roads must be parts, not voxel terrain
  (terrain ripple throws bikes and karts into the air 36 to 46 % of the time); sustained grade 10 to
  12 %; crest radius at least 2v²/21.9 and sag at least v²/21.9; folds between road parts at most
  0.025 rad; hairpin centreline radius at least 30; cars float in water, so a water reset is needed;
  the old flight ceiling of 420 is too low.
- `terrain-tech.md`: Roblox terrain technology, with a Studio benchmark.
- `bridges-and-map.md`: suspension bridge proportions and open-world map design.

## Designs
- `design-landmark-first.md` and `.png`: the base design (called design-vista in the spec).
- `design-driver-first.md` and `.png`: the design whose driving rules were grafted on (design-drive).

## Previews of the final offline build (`previews/`)
Rendered from the real Luau output in the offline mock, before any Studio bake.
- `map.png`: the whole island from above, with roads, structures, pads and region names.
- `profiles.png`: the elevation profile of every road.
- `oblique_volcano.png`, `oblique_windward.png`, `oblique_emberline.png`, `oblique_kestrel.png`,
  `oblique_seam.png`: Mount Emberhold, the two suspension bridges, the Kestrel Gorge Arch, and the
  seam between the central complex, the gate plazas and the footbridges.
- `farview.png`: the far-view mesh the client shows past the streamed terrain, beside the real
  terrain.
