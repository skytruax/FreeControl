-- What FreeControl keeps of a call the game refuses, against Blizzard's real Forever interface
-- code, in the wow-ui-sim simulator. Run with tools/sim/run.sh, in the pass of the Esc key: that
-- is the one pass in which refusals are expected (01_esc.lua says why).
--
-- The simulator refuses a protected frame of ours being touched by ordinary code in a fight, and
-- says so with the game's own event while the call is still being made, as the game does. So
-- the look at the stack that FreeControl takes at that moment is taken for real here. Two things
-- differ. The simulator names the call it refused ("FreeControlBar:SetScale()"); the game
-- names every one of them "UNKNOWN()", which is why where it was asked from has to be kept.
-- And the simulator lets a guarded console variable be changed in a fight, which the game does
-- not: that FreeControl does not ask for it can be seen here, the refusal itself cannot.
local ns = FreeControl

local function Kept(from)
	local found = {}
	local problems = ns.GetProblems()
	for index = from + 1, #problems do
		found[#found + 1] = problems[index]
	end
	return found
end

test("the simulator has the game's account of the stack, and its word on the guarded variables", function()
	assertEquals("function", type(debugstack))
	assertEquals(true, (select(6, C_CVar.GetCVarInfo("SoftTargetInteract"))))
	assertEquals(true, (select(6, C_CVar.GetCVarInfo("SoftTargetInteractRange"))))
	assertEquals(false, (select(6, C_CVar.GetCVarInfo("GamePadEnable"))))
end)

test("a call the game refuses is kept with the line that asked for it, the step and the fight", function()
	ns.Refresh()
	local before = #ns.GetProblems()
	assertTrue(before < 8) -- room in the list for one more
	A_Admin.SetInCombat(true)
	ns.Doing("placing the bar", ns.Bars.Apply, ns.Bars) -- the bar is protected: not in a fight
	A_Admin.SetInCombat(false)
	local kept = Kept(before)
	assertTrue(#kept > 0)
	local refusal = kept[1].refusal
	assertEquals(true, refusal.fight)
	assertEquals("placing the bar", refusal.step)
	assertTrue(refusal.where ~= nil)
	assertTrue(refusal.where:find("Bars%.lua:%d+") ~= nil)
	local lines = ns.DescribeProblem(kept[1])
	assertTrue(lines[2]:find("in a fight, while placing the bar") ~= nil)
	assertTrue(lines[3]:find("^Asked from: .*Bars%.lua:%d+") ~= nil)
	ns.Refresh() -- out of the fight: everything as it was
	assertTrue(FreeControlBar:IsShown())
end)

test("leaving in the middle of a fight leaves the guarded variables be, and keeps the player's own values", function()
	ns.Refresh()
	assertEquals("3", GetCVar("SoftTargetInteract"))
	local own = ns.db.cvarBackup.SoftTargetInteract
	local ownRange = ns.db.cvarBackup.SoftTargetInteractRange
	assertTrue(own ~= nil and own ~= "3")
	assertTrue(ownRange ~= nil)
	local tip = ns.db.cvarBackup.interactKeyWarningTutorial
	assertTrue(tip ~= nil)
	A_Admin.SetInCombat(true)
	A_Admin.FireEvent("PLAYER_LOGOUT")
	assertEquals("3", GetCVar("SoftTargetInteract")) -- not asked for: the game would have refused
	assertEquals(20, tonumber(GetCVar("SoftTargetInteractRange")))
	assertEquals(own, ns.db.cvarBackup.SoftTargetInteract) -- and what is owed is kept
	assertEquals(ownRange, ns.db.cvarBackup.SoftTargetInteractRange)
	assertEquals(tip, GetCVar("interactKeyWarningTutorial")) -- one the game does not guard went back
	assertEquals(nil, ns.db.cvarBackup.interactKeyWarningTutorial)
	assertTrue(ns.CVars.waiting.SoftTargetInteract)
	A_Admin.SetInCombat(false) -- had the player stayed: the fight ends and the settings are applied again
	assertEquals(nil, ns.CVars.waiting.SoftTargetInteract)
	assertEquals("3", GetCVar("SoftTargetInteract"))
	assertEquals(own, ns.db.cvarBackup.SoftTargetInteract)
	assertEquals("1", GetCVar("interactKeyWarningTutorial"))
end)
