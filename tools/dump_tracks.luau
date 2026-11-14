-- Prints every tier's expanded centreline for tools/plot_tracks.py.
local Tracks = require("../src/shared/Config/Tracks")
for _, t in Tracks.Tiers do
	print("TRACK", t.name:gsub(" ", "_"), t.width)
	for _, p in t.points do
		print("V", p[1], p[2], p[3] or 0)
	end
	for _, p in Tracks.expand(t) do
		print("P", p[1], p[2])
	end
end
