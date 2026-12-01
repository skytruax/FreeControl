-- The four jobs that step through the party, against a party: the simulator's own four members.
-- tools/sim/tests runs solo; tools/sim/run.sh runs this folder in a second, short pass with the
-- party there. What is Blizzard's own here: the restricted environment FreeControl's snippet
-- picks the member in (UnitExists among it), the wrapping of that snippet round the click, and
-- the secure action button that does the targeting. Who is in a party in the game, and in which
-- places, is the game's doing.
local ns = FreeControl

local refused = {}
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("ADDON_ACTION_BLOCKED")
watcher:RegisterEvent("ADDON_ACTION_FORBIDDEN")
watcher:SetScript("OnEvent", function(_, event, addon, what)
	refused[#refused + 1] = event .. ": " .. tostring(addon) .. " " .. tostring(what)
end)

-- A press and its release from a secure call stack, as a key bound to the button makes them.
-- Returns the unit the button targeted.
local function Press(button)
	SimInput.Click(button, "LeftButton", true)
	SimInput.Click(button, "LeftButton", false)
	return button:GetAttribute("unit")
end

test("the party buttons step through the party and target each member, in a fight", function()
	for place = 1, 4 do
		assertTrue(UnitExists("party" .. place)) -- the simulator's party is there
	end
	A_Admin.SetInCombat(true)
	assertEquals("party1", Press(FreeControlPartyNext))
	assertEquals(UnitName("party1"), UnitName("target"))
	assertEquals("party2", Press(FreeControlPartyNext))
	assertEquals(UnitName("party2"), UnitName("target"))
	assertEquals("party1", Press(FreeControlPartyPrev))
	assertEquals("party4", Press(FreeControlPartyLast))
	assertEquals(UnitName("party4"), UnitName("target"))
	assertEquals("party1", Press(FreeControlPartyNext)) -- after the last comes the first again
	assertEquals("party4", Press(FreeControlPartyPrev)) -- and before the first, the last
	assertEquals("party1", Press(FreeControlPartyFirst))
	assertEquals(UnitName("party1"), UnitName("target"))
	A_Admin.SetInCombat(false)
	assertEquals("", table.concat(refused, " | "))
	assertEquals(0, #ns.GetProblems())
end)

test("a party button on the bar is bound by the secure header and targets from a key press", function()
	ns.db.roles[1] = "cmd:FREECONTROL_PARTYLAST"
	assertTrue(ns.RequestRefresh())
	assertEquals("CLICK FreeControlPartyLast:LeftButton", GetBindingAction("PADDLEFT", true))
	A_Admin.SetInCombat(true)
	SimInput.PressKey("PADDLEFT")
	assertEquals(UnitName("party4"), UnitName("target"))
	A_Admin.SetInCombat(false)
	ns.db.roles[1] = "action"
	assertTrue(ns.RequestRefresh())
	assertEquals("", table.concat(refused, " | "))
	assertEquals(0, #ns.GetProblems())
end)
