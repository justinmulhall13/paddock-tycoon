--!strict
-- One team per plot, named for its colour so players can tell them apart at a glance. Colours are
-- hex strings (Color3.fromHex on use) so the file stays pure Luau. `id` is the stable save/network
-- key (old fictional names kept so saves and remotes don't change); `name` is what players see.

export type Team = {
	id: string,
	name: string,
	primary: string,
	secondary: string,
	accent: string,
	emblem: string, -- which procedural emblem the builders draw
	motto: string,
}

local Teams = {}

Teams.List = {
	{ id = "Vesuvio", name = "Red", primary = "#C1121F", secondary = "#F2EDE4", accent = "#C9A227", emblem = "Chevron", motto = "Born from fire." },
	{ id = "Kestrel", name = "Orange", primary = "#FF6F1F", secondary = "#2A2C30", accent = "#8FD3F4", emblem = "Wings", motto = "Strike first." },
	{ id = "Argent", name = "Silver", primary = "#C7CCD1", secondary = "#101214", accent = "#14B8A6", emblem = "Carets", motto = "Precision is speed." },
	{ id = "Tempest", name = "Blue", primary = "#13203F", secondary = "#E23D3D", accent = "#FFC72C", emblem = "Bolt", motto = "Bring the storm." },
	{ id = "Ironbridge", name = "Green", primary = "#0E4D3A", secondary = "#C8A951", accent = "#EDEAE0", emblem = "Arch", motto = "Built to last." },
	{ id = "Flare", name = "Pink", primary = "#FF3E9A", secondary = "#0B0B0F", accent = "#FFFFFF", emblem = "Starburst", motto = "Light it up." },
} :: { Team }

Teams.ById = {} :: { [string]: Team }
for _, t in Teams.List do
	Teams.ById[t.id] = t
end

return Teams
