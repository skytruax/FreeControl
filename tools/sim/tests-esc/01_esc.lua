-- The Esc key, against Blizzard's real Forever interface code, in the wow-ui-sim simulator.
-- Run with tools/sim/run.sh: its third pass, on its own because of what it leaves behind (below).
--
-- The Esc key and the Game menu command run Blizzard's ToggleGameMenu (Blizzard_GameMenuEsc),
-- which goes down a list of handlers and opens the game menu only if none of them takes the
-- press. Two of them (Blizzard_Game/Shared/Game.lua) ask CanAutoSetGamePadCursorControl first:
-- where that says the game may bring the stick pointer out by itself, one brings it out and the
-- other puts it away on the next press, and the menu stays shut. A player reported just that
-- after using FreeControl's mouse button: Esc turned the pointer on and off and no longer opened
-- the menu. With mouse mode on FreeControl now sets the console variable that function goes by.
--
-- The handlers and the menu here are Blizzard's own. What stands in is the client's stick
-- pointer, which the simulator does not have (as in tests/01_freecontrol.lua), and the client's
-- answer to that question: no where the console variable is off, and otherwise yes whenever the
-- pointer is not already where it is asked to be. What else the client goes by is not documented.
--
-- The press comes from this test and not from a key, so the simulator refuses the protected
-- calls the handlers make on the way (stop casting, stop targeting, drop the target), under
-- FreeControl's name because this file is loaded from its folder, and puts up its dialog about
-- that, which would take the next press of Esc. Neither happens to a real key. The dialog is
-- taken down here, and those three refusals are the only ones let through; FreeControl notes
-- them down as its own all the same, which is why no other test shares this pass.
local ns = FreeControl

local refused = {}
local watcher = CreateFrame("Frame")
watcher:RegisterEvent("ADDON_ACTION_BLOCKED")
watcher:RegisterEvent("ADDON_ACTION_FORBIDDEN")
watcher:SetScript("OnEvent", function(_, _, _, what)
	refused[#refused + 1] = tostring(what)
end)
local HANDLERS_OWN = { ["SpellStopCasting()"] = true, ["SpellStopTargeting()"] = true, ["ClearTarget()"] = true }

local cursorOut = false
SetGamePadCursorControl = function(enabled)
	cursorOut = enabled and true or false
end
IsGamePadCursorControlEnabled = function() return cursorOut end
SetGamePadFreeLook = function() end
IsGamePadFreelookEnabled = function() return not cursorOut end
CanAutoSetGamePadCursorControl = function(enable)
	if GetCVar("GamePadCursorAutoEnable") ~= "1" then return false end
	return cursorOut ~= (enable and true or false)
end

local function PressEsc()
	ToggleGameMenu()
	if StaticPopup_Visible("ADDON_ACTION_FORBIDDEN") then
		StaticPopup_Hide("ADDON_ACTION_FORBIDDEN")
	end
end

test("the simulator knows the console variable, and as a fresh client has it", function()
	assertEquals("1", GetCVar("GamePadCursorAutoEnable")) -- no stick pointer yet: FreeControl left it alone
	ns.Refresh() -- with the stick pointer now there
	assertTrue(ns.Mouse:IsEnabled())
	assertEquals("0", GetCVar("GamePadCursorAutoEnable")) -- mouse mode is on: the game's rule is switched off
	assertEquals("1", ns.db.cvarBackup.GamePadCursorAutoEnable) -- and the player's own value kept
end)

test("with mouse mode on, Blizzard's Esc handlers open and close the game menu, pointer out or away", function()
	assertFalse(cursorOut)
	assertEquals("open the game menu", ns.Mouse:DescribeEsc())
	PressEsc()
	assertTrue(GameMenuFrame:IsShown())
	assertFalse(cursorOut)
	PressEsc()
	assertFalse(GameMenuFrame:IsShown())
	assertFalse(cursorOut)
	SlashCmdList.FREECONTROL("mouse") -- and with the pointer out
	assertTrue(cursorOut)
	PressEsc()
	assertTrue(GameMenuFrame:IsShown())
	assertTrue(cursorOut)
	PressEsc()
	assertFalse(GameMenuFrame:IsShown())
	assertTrue(cursorOut) -- it is the mouse button's to put away
	SlashCmdList.FREECONTROL("mouse")
	assertFalse(cursorOut)
end)

test("where the player asks for the game's rule back, the same handlers move the pointer and leave the menu shut, as was reported", function()
	SlashCmdList.FREECONTROL("windowpointer on")
	assertEquals("1", GetCVar("GamePadCursorAutoEnable"))
	assertEquals("bring the pointer out, and not open the game menu", ns.Mouse:DescribeEsc())
	PressEsc()
	assertTrue(cursorOut)
	assertFalse(GameMenuFrame:IsShown())
	assertEquals("put the pointer away, and not open the game menu", ns.Mouse:DescribeEsc())
	PressEsc()
	assertFalse(cursorOut)
	assertFalse(GameMenuFrame:IsShown())
	PressEsc()
	assertTrue(cursorOut) -- and out again: on and off, and never the menu
	assertFalse(GameMenuFrame:IsShown())
	PressEsc()
	assertFalse(cursorOut)
	SlashCmdList.FREECONTROL("windowpointer off")
	assertEquals("0", GetCVar("GamePadCursorAutoEnable"))
	PressEsc()
	assertTrue(GameMenuFrame:IsShown())
	PressEsc()
	assertFalse(GameMenuFrame:IsShown())
end)

test("with mouse mode off the game's rule is the game's again, and switching FreeControl off puts the variable back", function()
	SlashCmdList.FREECONTROL("mouse off")
	assertEquals("1", GetCVar("GamePadCursorAutoEnable"))
	PressEsc()
	assertTrue(cursorOut) -- the game's own way to the pointer, for a controller with no button for it
	assertFalse(GameMenuFrame:IsShown())
	PressEsc()
	assertFalse(cursorOut)
	SlashCmdList.FREECONTROL("mouse on")
	assertEquals("0", GetCVar("GamePadCursorAutoEnable"))
	SlashCmdList.FREECONTROL("off")
	assertEquals("1", GetCVar("GamePadCursorAutoEnable"))
	SlashCmdList.FREECONTROL("on")
	assertEquals("0", GetCVar("GamePadCursorAutoEnable"))
end)

test("nothing was refused but the three calls Blizzard's handlers make themselves", function()
	assertTrue(#refused > 0) -- the simulator does refuse them, so the list is being kept
	local others = {}
	for _, what in ipairs(refused) do
		if not HANDLERS_OWN[what] then others[#others + 1] = what end
	end
	assertEquals("", table.concat(others, " | "))
end)
