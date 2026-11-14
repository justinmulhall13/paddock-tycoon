local P = require("../src/shared/Config/Progress")
local d = P.derive({ v_RustyBike = true, t_junk = true })
print(d.bestVehicle, d.bonusPct, P.incomeRate(d, 1))
print(#P.nextItems({}, 0), P.seasonFee(0), P.available({}, 0, "v_RoadBike"))
