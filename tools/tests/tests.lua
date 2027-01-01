-- Scenarios for FreeControl, run against tools/tests/wowmock.lua. Each test gets a fresh Lua state.
local M = Mock
local ns

local function eq(actual, expected, what)
	if actual ~= expected then
		error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
	end
end

local function truthy(value, what)
	if not value then error((what or "value") .. ": expected something true, got " .. tostring(value), 2) end
end

-- The addon runs in an environment that passes everything through to the real globals but notes
-- each name it reads or writes, so `run.py --globals` can list every client API it depends on.
GLOBAL_READS, GLOBAL_WRITES = {}, {}
TRACKED = setmetatable({}, {
	__index = function(_, key)
		GLOBAL_READS[key] = true
		return _G[key]
	end,
	__newindex = function(_, key, value)
		GLOBAL_WRITES[key] = true
		_G[key] = value
	end,
})

-- Loads the addon the way the client does: every file in the .toc, in order, sharing one table.
-- With `loadingOnly` the login is left for the scenario to send.
local function Load(saved, loadingOnly)
	FreeControlDB = saved
	ns = {}
	for line in ReadFile("FreeControl/FreeControl.toc"):gmatch("[^\r\n]+") do
		if line ~= "" and not line:match("^#") then
			local chunk = assert(loadstring(ReadFile("FreeControl/" .. line), "@FreeControl/" .. line))
			setfenv(chunk, TRACKED)
			chunk("FreeControl", ns)
		end
	end
	M.Fire("ADDON_LOADED", "FreeControl")
	if loadingOnly then
		return ns
	end
	M.Fire("PLAYER_LOGIN")
	M.Fire("PLAYER_ENTERING_WORLD")
	return ns
end

local function Binding(key)
	local binding = M.bindings[key]
	return binding and (binding.kind .. ":" .. binding.target) or nil
end

local function Used()
	local slots = {}
	for i, use in ipairs(M.used) do slots[i] = use.slot end
	return table.concat(slots, ",")
end

local function Printed(pattern)
	for _, line in ipairs(M.printed) do
		if line:find(pattern) then return true end
	end
	return false
end

local function Slots(set)
	local out = {}
	for index = 1, 8 do out[index] = tostring(ns.Buttons:GetSlot(set, index) or "-") end
	return table.concat(out, " ")
end

-- Opens a settings page the way the settings window does: by showing it.
local function Open(panel)
	panel:Hide()
	panel:Show()
end

TESTS = {}
-- A scenario also fails if the addon reported an error to the game along the way (the addon
-- catches errors in its event handlers so that one bad handler cannot stop the rest), unless
-- the scenario is about exactly that and says so with M.expectErrors.
local function test(name, fn)
	TESTS[#TESTS + 1] = { name = name, fn = function()
		local ok, problem = xpcall(fn, function(e) return debug.traceback(tostring(e), 2) end)
		if not M.expectErrors and #M.luaErrors > 0 then
			error("the addon raised an error: " .. M.luaErrors[1] .. (ok and "" or "\nand then: " .. tostring(problem)), 0)
		end
		if not ok then error(problem, 0) end
	end }
end

---------------------------------------------------------------------------
test("loads, builds 32 slots and shows the bar", function()
	Load()
	truthy(ns.IsBuilt(), "built")
	truthy(M.frames.FreeControlBar:IsShown(), "bar shown")
	for set = 0, 3 do
		for index = 1, 8 do
			truthy(M.frames[("FreeControlButton%d_%d"):format(set, index)], "visible button")
			truthy(M.frames[("FreeControlKey%d_%d"):format(set, index)], "key button")
		end
	end
	eq(ns.Buttons:IsSecureClickMissing(), false, "secure click check")
	eq(M.frames.FreeControlButton1_1:GetScript("OnClick"), SecureActionButton_OnClick, "visible OnClick is the secure one")
	eq(M.frames.FreeControlKey1_1:GetScript("OnClick"), SecureActionButton_OnClick, "key OnClick is the secure one")
	eq(M.category ~= nil, true, "settings page registered")
end)

test("slots match Blizzard's controller-bar layout", function()
	Load()
	eq(Slots(1), "185 186 187 188 189 190 191 192", "LT set")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "RT set")
	eq(Slots(3), "201 202 203 204 205 206 207 208", "LT+RT set")
	eq(Slots(0), "181 182 183 184 - - - -", "no-trigger set (face buttons are commands by default)")
end)

test("default bindings: D-pad slots, Interact / mouse cursor / Cancel / Jump", function()
	Load()
	eq(Binding("PADLTRIGGER"), "click:FreeControlTrigger1", "left trigger")
	eq(Binding("PADRTRIGGER"), "click:FreeControlTrigger2", "right trigger")
	eq(Binding("PADDLEFT"), "click:FreeControlKey0_1", "d-pad left")
	eq(Binding("PADDUP"), "click:FreeControlKey0_2", "d-pad up")
	eq(Binding("PADDRIGHT"), "click:FreeControlKey0_3", "d-pad right")
	eq(Binding("PADDDOWN"), "click:FreeControlKey0_4", "d-pad down")
	eq(Binding("PAD3"), "cmd:INTERACTTARGET", "X = interact")
	eq(Binding("PAD4"), "click:FreeControlMouse", "Y = mouse cursor on / off, through the secure mouse button")
	eq(Binding("PAD2"), "cmd:TOGGLEGAMEMENU", "B = cancel")
	eq(Binding("PAD1"), "cmd:JUMP", "A = jump")
end)

test("a key casts once, on press; the button looks held meanwhile and springs back, in combat too", function()
	Load()
	M.actions[182] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local fc = M.frames.FreeControlButton0_2.fc
	eq(fc.pressShade:GetAlpha(), 0, "not held to begin with")
	eq(fc.icon.calls.SetTexCoord[1], 0.07, "a square icon is cropped at rest")
	M.EnterCombat()
	M.KeyDown("PADDUP")
	eq(Used(), "182", "cast on press")
	eq(fc.pressShade:GetAlpha(), 1, "held look, at once")
	truthy(fc.base.calls.SetTexCoord[1] < 0, "art drawn smaller while held")
	truthy(fc.icon.calls.SetTexCoord[1] < 0.07, "icon drawn smaller while held")
	M.KeyUp("PADDUP")
	eq(Used(), "182", "no second cast on release")
	M.Advance(0.05)
	truthy(fc.pressShade:GetAlpha() > 0 and fc.pressShade:GetAlpha() < 1, "springing back")
	M.Advance(0.2)
	eq(fc.pressShade:GetAlpha(), 0, "back to rest")
	eq(fc.base.calls.SetTexCoord[1], 0, "art back to full size")
	eq(fc.icon.calls.SetTexCoord[1], 0.07, "icon back to its crop")
	M.LeaveCombat()
end)

test("a key casts on press even with the game's 'cast on key down' switched off", function()
	M.cvars.ActionButtonUseKeyDown = "0"
	Load()
	M.KeyDown("PADDUP")
	eq(Used(), "182", "cast on press, like Blizzard's own controller buttons")
	M.KeyUp("PADDUP")
	eq(Used(), "182", "nothing more on release")
end)

test("in combat the game seals a cooldown's numbers, and the sweep of what was just used still shows at once", function()
	Load()
	local cooldown = M.frames.FreeControlButton0_2.fc.cooldown
	M.actions[182] = { texture = "kick", spell = 1766, cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(cooldown.__cooldown, nil, "no cooldown yet")
	M.EnterCombat()
	truthy(issecretvalue(C_ActionBar.GetActionCooldown(182).duration), "this model seals the numbers in combat")
	M.KeyDown("PADDUP")
	-- No time has passed, and (checked after every test) nothing was refused or raised an error.
	truthy(cooldown.__cooldown, "cooldown showing at once")
	eq(cooldown.__cooldown[2], 10, "its duration")
	M.KeyUp("PADDUP")
	M.LeaveCombat()
end)

test("a cooldown shows the same way on a client that seals nothing", function()
	M.secretRestrictions = false
	Load()
	local cooldown = M.frames.FreeControlButton0_2.fc.cooldown
	M.actions[182] = { texture = "kick", cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.EnterCombat()
	M.Tap("PADDUP")
	eq(cooldown.__cooldown and cooldown.__cooldown[2], 10, "cooldown showing")
	M.LeaveCombat()
end)

for _, event in ipairs({ "SPELL_UPDATE_COOLDOWN", "ACTIONBAR_UPDATE_COOLDOWN" }) do
	test("a cooldown shows when " .. event .. " is the only event the game raises for it", function()
		M.cooldownEvents = { event }
		Load()
		local cooldown = M.frames.FreeControlButton0_2.fc.cooldown
		M.actions[182] = { texture = "gouge", cooldownOnUse = 10 }
		M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
		M.EnterCombat()
		M.Tap("PADDUP")
		eq(cooldown.__cooldown and cooldown.__cooldown[2], 10, "cooldown showing")
		M.LeaveCombat()
	end)
end

test("an item's cooldown is picked up from the bag event", function()
	Load()
	local cooldown = M.frames.FreeControlButton0_2.fc.cooldown
	M.actions[182] = { texture = "potion" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.EnterCombat()
	M.actions[182].cooldown = { M.now, 120 }
	M.Fire("BAG_UPDATE_COOLDOWN")
	eq(cooldown.__cooldown and cooldown.__cooldown[2], 120, "potion cooldown showing")
	M.LeaveCombat()
end)

test("a cooldown that is reset early comes off the button with the next event, in combat too", function()
	Load()
	local cooldown = M.frames.FreeControlButton0_2.fc.cooldown
	M.actions[182] = { texture = "gouge", cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.EnterCombat()
	M.Tap("PADDUP")
	truthy(cooldown.__cooldown, "running")
	M.actions[182].cooldown = nil
	M.Fire("SPELL_UPDATE_COOLDOWN", 182)
	eq(cooldown.__cooldown, nil, "cleared")
	M.LeaveCombat()
end)

test("the bar does not poll: no cooldown is read unless the game raises an event", function()
	Load()
	M.actions[182] = { texture = "kick" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local readings = 0
	local read = C_ActionBar.GetActionCooldown
	C_ActionBar.GetActionCooldown = function(slot)
		readings = readings + 1
		return read(slot)
	end
	M.Tap("PADDUP")
	for _ = 1, 60 do M.Advance(0.05) end -- three seconds
	eq(readings, 0, "readings with no event")
	M.Fire("SPELL_UPDATE_COOLDOWN", 182)
	C_ActionBar.GetActionCooldown = read
	eq(readings, 1, "one reading per filled slot per event")
end)

test("a charge count is passed on while it is sealed, never read", function()
	Load()
	M.actions[182] = { texture = "bandage", count = "5" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local count = M.frames.FreeControlButton0_2.fc.count
	eq(count:GetText(), "5", "plain out of combat")
	M.EnterCombat()
	M.actions[182].count = "4"
	M.Fire("BAG_UPDATE")
	truthy(M.IsSealed(count:GetText()), "handed to the font string still sealed")
	eq(M.Unseal(count:GetText()), "4", "and it is the new count")
	M.LeaveCombat()
end)

test("a button that cannot be drawn is reported, not hidden, and the buttons after it still update", function()
	Load()
	M.actions[182] = { texture = "kick" }
	M.actions[183] = { texture = "gouge" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Errors since login: none"), "status says so while there are none")
	local read = C_ActionBar.GetActionCooldown
	C_ActionBar.GetActionCooldown = function(slot)
		if slot == 182 then error("the game changed its mind about slot 182") end
		return read(slot)
	end
	M.actions[183].cooldown = { M.now, 10 }
	M.expectErrors = true
	M.Fire("SPELL_UPDATE_COOLDOWN", 183)
	M.Fire("SPELL_UPDATE_COOLDOWN", 183)
	C_ActionBar.GetActionCooldown = read
	eq(M.frames.FreeControlButton0_3.fc.cooldown.__cooldown[2], 10, "the button after the failing one")
	eq(#M.luaErrors, 2, "every error reached the game's error handler")
	truthy(M.luaErrors[1]:find("changed its mind"), "with its text")
	local said = 0
	for _, line in ipairs(M.printed) do
		if line:find("Something went wrong inside FreeControl") then said = said + 1 end
	end
	eq(said, 1, "said in chat, once")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("2 time%(s%): .*changed its mind"), "status lists it with how often it happened")
end)

test("an error in one event handler does not stop the other handlers of that event", function()
	Load()
	local ran = false
	ns.On("PLAYER_TARGET_CHANGED", function() error("first handler fails") end)
	ns.On("PLAYER_TARGET_CHANGED", function() ran = true end)
	M.expectErrors = true
	M.Fire("PLAYER_TARGET_CHANGED")
	truthy(ran, "second handler ran")
	truthy(M.luaErrors[1]:find("first handler fails"), "and the error was reported")
end)

test("/fc trace records what the game says about a used ability, and never touches a sealed value", function()
	Load()
	M.actions[182] = { texture = "kick", spell = 1766, cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	SlashCmdList.FREECONTROL("trace")
	truthy(Printed("Recording for 20 seconds"), "says that it started")
	M.EnterCombat()
	M.Advance(0.5)
	M.KeyDown("PADDUP")
	M.KeyUp("PADDUP")
	M.Advance(0.3)
	M.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-1", 1766)
	M.Fire("UNIT_SPELLCAST_SUCCEEDED", "target", M.Seal("Cast-2"), M.Seal(99)) -- someone else's: not asked for
	M.Fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "Cast-3", 424242)
	M.Fire("BAG_UPDATE_COOLDOWN")
	M.Fire("SPELL_UPDATE_COOLDOWN", M.Seal(1766)) -- an event may carry a sealed value too
	M.LeaveCombat()
	SlashCmdList.FREECONTROL("trace")
	local window = M.frames.FreeControlTrace
	truthy(window and window:IsShown(), "the box is up")
	local text = window.edit:GetText()
	local function Has(pattern, what)
		truthy(text:find(pattern), what .. " in:\n" .. text)
	end
	Has("FreeControl test, game interface 16001, out of combat", "the header")
	Has("seals combat values from addons: yes, but cooldowns are not sealed right now", "what the client says about sealing")
	Has("PLAYER_REGEN_DISABLED", "combat starting")
	Has("SPELL_UPDATE_COOLDOWN 1766", "the cooldown event and its spell")
	Has("ACTIONBAR_UPDATE_COOLDOWN", "the action bar event")
	Has("USED [^\n]*slot 182, spell 1766, in combat", "the press")
	Has("slot: running, sealed | spell: running, sealed | sweep: showing, sealed", "what the game and the button said, sealed")
	Has("UNIT_SPELLCAST_SUCCEEDED 1766", "the player's cast")
	Has("BAG_UPDATE_COOLDOWN\n[^\n]*SPELL_UPDATE_COOLDOWN sealed", "a sealed event value is written as such")
	Has("PLAYER_REGEN_ENABLED\n[^\n]*right after: slot: running, 10.0s", "the numbers once the fight is over")
	eq(text:find("<sealed>", 1, true), nil, "no sealed value was turned into text")
	eq(select(2, text:gsub("UNIT_SPELLCAST_SUCCEEDED", "")), 1, "nobody else's casts, sealed or not")
	eq(ns.Trace.active, false, "stopped")
	eq(#M.events.UNIT_SPELLCAST_SUCCEEDED, 0, "and no longer listening")
end)

test("/fc trace stops by itself, and does nothing at all while it is off", function()
	Load()
	M.actions[182] = { texture = "kick", cooldownOnUse = 10 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	M.Tap("PADDUP")
	eq(M.frames.FreeControlTrace, nil, "no box before it is ever used")
	eq(M.events.UNIT_SPELLCAST_SENT, nil, "not listening while off")
	SlashCmdList.FREECONTROL("trace")
	eq(ns.Trace.active, true, "recording")
	M.Tap("PADDUP")
	M.Advance(10)
	eq(ns.Trace.active, true, "still recording after ten seconds")
	M.Advance(11)
	eq(ns.Trace.active, false, "stopped after twenty")
	truthy(Printed("Trace ready"), "and said so")
	truthy(M.frames.FreeControlTrace.edit:GetText():find("USED"), "with what it saw")
end)

test("cooldown numbers are on by default, skip the global cooldown, and can be switched off", function()
	Load()
	M.actions[182] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local cooldown = M.frames.FreeControlButton0_2.fc.cooldown
	eq(cooldown.__calls.SetHideCountdownNumbers[1], false, "numbers shown")
	truthy(cooldown.__calls.SetMinimumCountdownDuration[1] > 1500, "not for a 1.5 second global cooldown")
	SlashCmdList.FREECONTROL("numbers off")
	eq(ns.db.cooldownNumbers, false, "saved")
	eq(cooldown.__calls.SetHideCountdownNumbers[1], true, "numbers hidden")
	SlashCmdList.FREECONTROL("numbers on")
	eq(cooldown.__calls.SetHideCountdownNumbers[1], false, "and back")
end)

test("a held button does not stay looking pressed when its key moves to another set", function()
	Load()
	M.actions[182] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local fc = M.frames.FreeControlButton0_2.fc
	M.KeyDown("PADDUP")
	eq(fc.pressShade:GetAlpha(), 1, "held")
	M.KeyDown("PADLTRIGGER") -- the D-pad now belongs to the left set
	M.Advance(0.3)
	eq(fc.pressShade:GetAlpha(), 0, "let go")
	M.KeyUp("PADDUP")
	M.KeyUp("PADLTRIGGER")
end)

test("command buttons look held while their key is down, but only with no trigger held", function()
	Load()
	local jump = ns.Buttons.role[8].fc
	M.KeyDown("PAD1")
	M.Advance(0.016)
	eq(jump.pressShade:GetAlpha(), 1, "held")
	M.KeyUp("PAD1")
	M.Advance(0.016)
	M.Advance(0.3)
	eq(jump.pressShade:GetAlpha(), 0, "released")
	M.KeyDown("PADRTRIGGER")
	M.KeyDown("PAD1") -- A now belongs to the right set
	M.Advance(0.016)
	eq(jump.pressShade:GetAlpha(), 0, "the Jump button is not what was pressed")
	eq(M.frames.FreeControlButton2_8.fc.pressShade:GetAlpha(), 1, "the right set's button is")
	M.KeyUp("PAD1")
	M.KeyUp("PADRTRIGGER")
end)

local function EnterCode(keys)
	for key in keys:gmatch("%S+") do
		M.KeyDown(key)
		M.Advance(.05)
		M.Advance(.05) -- another frame with the same key down is not another press
		M.KeyUp(key)
		M.Advance(.05)
	end
end
local directions = "PADDUP PADDUP PADDDOWN PADDDOWN PADDLEFT PADDRIGHT PADDLEFT PADDRIGHT "
local arrows = "UP UP DOWN DOWN LEFT RIGHT LEFT RIGHT " -- the same on the keyboard

test("the controller code plays the bundled sound once without taking over actions, cancel or jump", function()
	local plays = 0
	PlaySoundFile = function(path, channel)
		eq(path, "Interface\\AddOns\\FreeControl\\Art\\Feather.ogg")
		truthy(FileExists("FreeControl/Art/Feather.ogg"))
		eq(channel, "Master", "the main channel: heard with Sound Effects off too")
		plays = plays + 1
		return true
	end
	Load()
	M.EnterCombat()
	EnterCode(directions .. "PAD2")
	eq(plays, 0, "not before A")
	EnterCode("PAD1")
	eq(plays, 1, "no Start required")
	local replayAt = GetTime() + 12
	eq(Used(), "182,182,184,184,181,183,181,183")
	eq(M.commands[1][1], "TOGGLEGAMEMENU")
	eq(M.commands[3][1], "JUMP")
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 1, "no overlapping copies")
	M.Advance(replayAt - GetTime())
	EnterCode("PADDUP " .. directions .. "PAD2 PAD1")
	eq(plays, 2, "can restart after 12 seconds, even with an extra Up")
	eq(#M.luaErrors, 0)
end)

test("the tune shows one click-through picture that fades and returns on replay", function()
	local art = "Interface\\AddOns\\FreeControl\\Art\\Toasty"
	PlaySoundFile = function() return true end
	Load()
	M.EnterCombat()
	EnterCode(arrows .. "B")
	eq(M.textures[art], nil, "not before the last key")
	EnterCode("A")
	truthy(M.textures[art] and FileExists("FreeControl/Art/Toasty.tga"))
	local picture = M.all[#M.all]
	eq(picture:GetParent(), UIParent)
	eq(picture.__calls.EnableMouse[1], false)
	eq(picture.__calls.SetPoint[1], "BOTTOMRIGHT")
	truthy(picture:IsVisible())
	M.Advance(2.7)
	truthy(picture:GetAlpha() > 0 and picture:GetAlpha() < 1)
	M.Advance(.3)
	eq(picture:IsShown(), false)
	M.Advance(9)
	EnterCode(directions .. "PAD2 PAD1")
	truthy(picture:IsVisible(), "the same frame comes back")
	eq(picture:GetAlpha(), 1)
	eq(#M.luaErrors, 0)
end)

test("the controller code rejects wrong, held, interrupted, expired and disabled attempts", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	Load()
	EnterCode(directions:sub(8) .. "PAD2 PAD1")   -- an Up short
	EnterCode("PADDUP PADDUP PADDDOWN PADDLEFT PADDDOWN PADDRIGHT PADDLEFT PADDRIGHT PAD2 PAD1") -- two the wrong way round
	EnterCode(directions .. "PADDDOWN PAD2 PAD1") -- a Down too many
	EnterCode(directions .. "PAD1 PAD1")          -- one button twice is not the two
	EnterCode(directions)
	M.Advance(2.1)
	EnterCode("PAD2 PAD1")
	EnterCode(directions)
	SlashCmdList.FREECONTROL("off")
	EnterCode(directions .. "PAD2 PAD1")
	SlashCmdList.FREECONTROL("on")
	EnterCode("PAD2 PAD1")
	eq(plays, 0)
	-- Two at once, the right one checked last so that only the count of presses tells them apart.
	EnterCode(directions .. "PAD2")
	M.KeyDown("PADDLEFT")
	M.KeyDown("PAD1")
	M.Advance(.05)
	M.KeyUp("PADDLEFT")
	M.KeyUp("PAD1")
	M.Advance(.05)
	eq(plays, 0, "two buttons together are not a press of the code")
	M.KeyDown("PADDUP")
	for _ = 1, 4 do M.Advance(.05) end
	M.KeyUp("PADDUP")
	M.Advance(.05)
	EnterCode(directions:sub(15) .. "PAD2 PAD1")
	eq(plays, 0, "a held Up is one Up")
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 1, "still works after all that")
end)

test("the controller code takes the controller's B and A either way round, and reports a failed sound", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	-- Nothing hangs on the lettering: what the game says of it need not be what is printed on the pad.
	Load({ labelStyle = "nintendo" })
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 1)
	M.Advance(12)
	EnterCode(directions .. "PAD1 PAD2")
	eq(plays, 2, "and the other way round")
	M.Advance(12)
	PlaySoundFile = function() return false end
	EnterCode(directions .. "PAD1 PAD2")
	truthy(Printed("Could not play Feather%.ogg"))
end)

test("the controller code ignores every controller button that is not part of it", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	Load()
	local asked, ask = {}, IsKeyDown
	IsKeyDown = function(key) asked[key] = true; return ask(key) end
	EnterCode("PADDUP PADDUP PADPADDLE1 PADDDOWN PADDDOWN PADLSTICK PADDLEFT PADDRIGHT PADPADDLE2 PADDLEFT PADDRIGHT PADRSTICK PAD2 PAD1")
	eq(plays, 1, "other buttons pressed in between")
	M.Advance(12)
	EnterCode(directions .. "PAD1 PAD2")
	eq(plays, 2, "and the last two the other way round, on a pad the game takes for an Xbox one")
	truthy(asked.PADDUP and asked.PAD1 and asked.UP and asked.A)
	-- (X and Y are asked about by the bar itself, for the look of a button that is held.)
	for _, key in ipairs({ "PADPADDLE1", "PADPADDLE2", "PADLSTICK", "PADRSTICK", "PADLSHOULDER", "PADRSHOULDER", "PADBACK", "PADFORWARD" }) do
		eq(asked[key], nil, key .. " is not asked about for the code")
	end
	IsKeyDown = ask
	eq(#M.luaErrors, 0)
end)

test("the controller code takes the controller's own word where the game will not answer for its buttons", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	M.padBlind = true -- IsKeyDown says no for every controller button: only the keyboard is seen that way
	Load()
	EnterCode(directions .. "PAD2")
	eq(plays, 0, "not before A")
	EnterCode("PAD1")
	eq(plays, 1)
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 1, "no overlapping copies")
	M.Advance(12)
	EnterCode(directions .. "PAD1 PAD2")
	eq(plays, 2, "either way round here too")
	M.Advance(12)
	EnterCode("PADDUP UP PADDDOWN DOWN LEFT PADDRIGHT PADDLEFT RIGHT PAD2 A")
	eq(plays, 3, "and mixed with the keyboard")
	M.Advance(12)
	M.KeyDown("PADDUP")
	for _ = 1, 4 do M.Advance(.05) end
	M.KeyUp("PADDUP")
	M.Advance(.05)
	EnterCode(directions:sub(15) .. "PAD2 PAD1")
	EnterCode(directions:sub(8) .. "PAD2 PAD1")
	eq(plays, 3, "a held Up is one Up, and an Up short is not the code")
	eq(#M.luaErrors, 0)
end)

test("the controller code believes no button whose number and name do not agree", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	M.padBlind, M.padMisnamed = true, true
	Load()
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 0, "no button is taken on a guess")
	EnterCode(arrows .. "B A")
	eq(plays, 1, "the keyboard is as good as ever")
	eq(#M.luaErrors, 0)
end)

test("the controller code stops asking a controller that fails, says so once, and goes on with the keys", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	M.padStateFails = true
	Load()
	local asked = M.padAsked
	for _ = 1, 3 do M.Advance(.05) end
	eq(M.padAsked, asked + 1, "asked once, and not again after it failed")
	eq(#M.luaErrors, 1, "and the failure was reported")
	wipe(M.luaErrors)
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 1, "the game still answers for the buttons")
	M.Advance(12)
	EnterCode(arrows .. "B A")
	eq(plays, 2, "and for the keyboard")
end)

test("the controller code stops asking the controller once the game has answered for all six buttons", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	Load()
	M.Advance(.05)
	local before = M.padAsked
	M.Advance(.05)
	truthy(M.padAsked > before, "asked while nothing is known of the game's answers")
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 1, "both ways saw every press, and each counted once")
	local asked = M.padAsked
	M.Advance(12)
	EnterCode(directions .. "PAD1 PAD2")
	eq(M.padAsked, asked, "the game's own answers are enough from here on")
	eq(plays, 2)
end)

test("the controller code can be entered on the keyboard: the arrow keys, then B and A", function()
	local plays = 0
	PlaySoundFile = function(path, channel)
		eq(path, "Interface\\AddOns\\FreeControl\\Art\\Feather.ogg")
		eq(channel, "Master")
		plays = plays + 1
		return true
	end
	Load()
	EnterCode(arrows .. "B")
	eq(plays, 0, "not before A")
	EnterCode("A")
	eq(plays, 1)
	M.Advance(12)
	EnterCode(arrows .. "A B")
	EnterCode(arrows:sub(4) .. "B A")
	EnterCode(arrows)
	M.Advance(2.1)
	EnterCode("B A")
	eq(plays, 1, "A then B, an Up short or too long a wait is not the code")
	EnterCode("UP " .. arrows .. "B A")
	eq(plays, 2, "pressed right it plays again, even with an extra Up")
	eq(#M.luaErrors, 0)
end)

test("the controller code takes presses from the controller and the keyboard mixed", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	Load()
	EnterCode("PADDUP UP PADDDOWN DOWN LEFT PADDRIGHT PADDLEFT RIGHT B A")
	eq(plays, 1)
	M.Advance(12)
	EnterCode(arrows .. "PAD1 A")
	eq(plays, 2, "either of the controller's two for B, then the keyboard's A")
	M.Advance(12)
	EnterCode(arrows .. "B PAD2")
	eq(plays, 3, "the keyboard's B, then either of the controller's two for A")
	M.Advance(12)
	EnterCode(arrows .. "PAD1 B")
	EnterCode(arrows .. "A PAD1")
	eq(plays, 3, "the keyboard's own letters keep their order")
	EnterCode(arrows .. "B")
	M.KeyDown("PADDLEFT")
	M.KeyDown("A")
	M.Advance(.05)
	M.KeyUp("PADDLEFT")
	M.KeyUp("A")
	M.Advance(.05)
	eq(plays, 3, "a key and a button together are not a press of the code")
	eq(#M.luaErrors, 0)
end)

test("the controller code stays quiet while Pug Unit Frames plays the tune, and shows when it plays it itself", function()
	local plays = 0
	PlaySoundFile = function() plays = plays + 1; return true end
	Load()
	FeatherTunePlayingUntil = GetTime() + 12 -- Pug Unit Frames came to the last press first
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 0, "one copy at a time")
	eq(M.textures["Interface\\AddOns\\FreeControl\\Art\\Toasty"], nil, "no second picture")
	M.Advance(12)
	EnterCode(directions .. "PAD2 PAD1")
	eq(plays, 1, "free again once it has ended")
	local left = FeatherTunePlayingUntil - GetTime()
	truthy(left > 11.8 and left <= 12)
end)

test("the controller code does not repeat a failed sound Pug Unit Frames has just reported", function()
	Load()
	PlaySoundFile = function()
		FeatherTuneFailedAt = GetTime() -- Pug Unit Frames tried first in this frame and said so
		return false
	end
	EnterCode(directions .. "PAD2 PAD1")
	eq(Printed("Feather%.ogg"), false)
	M.Advance(1)
	PlaySoundFile = function() return false end
	EnterCode(directions .. "PAD2 PAD1")
	truthy(Printed("Could not play Feather%.ogg"))
	truthy(GetTime() - FeatherTuneFailedAt < 0.5, "it leaves the time of its own report, so Pug Unit Frames does not repeat it either")
end)

-- The colour a texture was last given, as text.
local function Colour(region)
	local c = region.calls.SetVertexColor
	return c and ("%.2f %.2f %.2f"):format(c[1], c[2], c[3]) or "none"
end
local GREEN, BLUE, PURPLE = "0.25 1.00 0.30", "0.00 0.44 0.87", "0.64 0.21 0.93"

test("the ring around an equipped item has the colour of the item's rarity", function()
	Load()
	M.itemQuality[900] = 3 -- a rare item
	M.actions[182] = { texture = "icon", equipped = true, item = 900 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local ring = M.frames.FreeControlButton0_2.fc.equipped
	eq(ring:GetAlpha(), 1, "ring shown")
	eq(Colour(ring), BLUE, "blue for a rare item, where 1.2.0 drew every ring green")
	M.itemQuality[900] = 4
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(Colour(ring), PURPLE, "purple for an epic one")
	M.actions[182].equipped = false
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(ring:GetAlpha(), 0, "no ring once it is no longer equipped")
	M.actions[182] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(ring:GetAlpha(), 0, "nor on an empty slot")
end)

test("an item the game has not loaded yet is ringed green until it has", function()
	Load()
	M.actions[182] = { texture = "icon", equipped = true, item = 901 }
	M.actions[183] = { texture = "icon", equipped = true, item = 902 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
	local ring, other = M.frames.FreeControlButton0_2.fc.equipped, M.frames.FreeControlButton0_3.fc.equipped
	eq(ring:GetAlpha(), 1, "ring shown")
	eq(Colour(ring), GREEN, "the green of the regular action bars meanwhile")
	M.itemQuality[901], M.itemQuality[902] = 3, 4
	M.Fire("GET_ITEM_INFO_RECEIVED", 902, true)
	eq(Colour(ring), GREEN, "another item's arrival does not touch it")
	eq(Colour(other), PURPLE, "only the ring that was waiting for that item")
	M.Fire("GET_ITEM_INFO_RECEIVED", 901, true)
	eq(Colour(ring), BLUE, "its own arrival colours it")
	M.itemQuality[901] = 4
	M.Fire("GET_ITEM_INFO_RECEIVED", 901, true)
	eq(Colour(ring), BLUE, "and after that the event is no longer of interest")
end)

test("an equipped item used through a macro keeps the green ring", function()
	Load()
	M.itemQuality[7] = 4 -- an item that happens to have the macro's number
	M.actions[182] = { texture = "icon", equipped = true, macro = 7 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local ring = M.frames.FreeControlButton0_2.fc.equipped
	eq(ring:GetAlpha(), 1, "ring shown")
	eq(Colour(ring), GREEN, "green: a macro's number is not an item")
end)

test("on a client that seals what is in a slot, the ring stays green and nothing fails", function()
	M.sealActionInfo = true
	Load()
	M.itemQuality[900] = 3
	M.actions[182] = { texture = "icon", equipped = true, item = 900, current = true }
	M.EnterCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local button = M.frames.FreeControlButton0_2
	eq(button.fc.equipped:GetAlpha(), 1, "ring shown")
	eq(Colour(button.fc.equipped), GREEN, "green, without reading the sealed item")
	eq(button:GetChecked(), true, "and the rest of the button was still drawn")
	M.LeaveCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	eq(Colour(button.fc.equipped), BLUE, "the rarity colour once the item can be read")
end)

test("triggers switch sets in combat without a protected-call error", function()
	Load()
	M.EnterCombat()
	M.KeyDown("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "left set held")
	eq(Binding("PADDUP"), "click:FreeControlKey1_2", "d-pad up now on the left set")
	eq(Binding("PAD1"), "click:FreeControlKey1_8", "A now on the left set")
	eq(Binding("PAD4"), "click:FreeControlKey1_6", "Y now on the left set")
	M.Tap("PAD1")
	eq(Used(), "192", "LT + A")

	M.KeyDown("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 3, "both held")
	M.Tap("PAD3")
	eq(Used(), "192,205", "LT + RT + X")

	M.KeyUp("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "right set after letting go of the left trigger")
	M.Tap("PADDLEFT")
	eq(Used(), "192,205,193", "RT + d-pad left")

	M.KeyUp("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 0, "back to no trigger")
	eq(Binding("PAD1"), "cmd:JUMP", "A is jump again")
	eq(Binding("PAD4"), "click:FreeControlMouse", "Y is the mouse button again")
	M.Tap("PAD1")
	eq(M.commands[1][1] .. "/" .. M.commands[1][2], "JUMP/down", "jump pressed")
	eq(M.commands[2][1] .. "/" .. M.commands[2][2], "JUMP/up", "jump released")
	M.LeaveCombat()
end)

test("the held set grows and the others fade, in combat too", function()
	Load()
	M.EnterCombat()
	M.KeyDown("PADRTRIGGER")
	eq(M.frames.FreeControlSet2:GetScale(), 1.2, "held set scale")
	eq(M.frames.FreeControlSet2:GetAlpha(), 1, "held set alpha")
	eq(M.frames.FreeControlSet0:GetScale(), 1, "other set scale")
	eq(M.frames.FreeControlSet0:GetAlpha(), 0.8, "other set alpha")
	truthy(ns.Bars.deco[2].shade:IsShown(), "faint shade behind the held set")
	eq(ns.Bars.deco[0].shade:IsShown(), false, "none elsewhere")
	M.KeyUp("PADRTRIGGER")
	eq(M.frames.FreeControlSet0:GetScale(), 1.2, "no-trigger set grows back")
	M.LeaveCombat()
end)

test("a key released after its trigger still ends on the button it started on", function()
	Load()
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PAD1")
	M.KeyUp("PADLTRIGGER")
	M.KeyUp("PAD1")
	eq(Used(), "192", "one cast")
	eq(M.frames.FreeControlButton1_8:GetButtonState(), "NORMAL", "not left looking pushed")
	eq(#M.commands, 0, "no stray jump")
end)

test("the mouse acts on release, so a drag can pick the action up first", function()
	Load()
	M.actions[185] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	local button = M.frames.FreeControlButton1_1
	eq(M.Click(button, "LeftButton", true), false, "press is not delivered")
	eq(M.Click(button, "LeftButton", false), true, "release is")
	eq(Used(), "185", "cast once, on release")
end)

test("drag and drop follows the action bar lock and never runs in combat", function()
	Load()
	M.actions[185] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	local button = M.frames.FreeControlButton1_1
	button:GetScript("OnDragStart")(button)
	eq(#M.picked, 0, "locked bars need the modifier")
	M.pickupModifier = true
	button:GetScript("OnDragStart")(button)
	eq(M.picked[1], 185, "picked up with the modifier")

	local target = M.frames.FreeControlButton2_3
	target:GetScript("OnReceiveDrag")(target)
	eq(M.placed[1], 195, "dropped on another slot")

	M.EnterCombat()
	button:GetScript("OnDragStart")(button)
	M.cursor = "spell"
	target:GetScript("OnReceiveDrag")(target)
	eq(#M.picked, 1, "no pick-up in combat")
	eq(#M.placed, 1, "no drop in combat")
	eq(#M.errors, 2, "the player is told why")
	M.LeaveCombat()
end)

test("buttons draw what is in their slot and follow changes", function()
	Load()
	local button = M.frames.FreeControlButton2_5
	eq(button.fc.icon:GetAlpha(), 0, "empty: no icon")
	eq(button.fc.glyph:GetAlpha(), 0.5, "empty: glyph")

	M.actions[197] = { texture = "fireball", count = "3", cooldown = { 10, 5 }, text = "aa", current = true }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 197)
	eq(button.fc.icon:GetTexture(), "fireball", "icon")
	eq(button.fc.icon:GetAlpha(), 1, "icon visible")
	eq(button.fc.glyph:GetAlpha(), 0, "glyph out of the way")
	eq(button.fc.count:GetText(), "3", "count")
	eq(button.fc.name:GetText(), "aa", "macro name")
	eq(button.fc.cooldown.__cooldown[2], 5, "cooldown running")
	eq(button:GetChecked(), true, "checked while current")

	M.actions[197].usable, M.actions[197].noMana = false, true
	M.Fire("ACTION_USABLE_CHANGED", { { slot = 197, usable = false, noMana = true } })
	eq(button.fc.icon.calls.SetVertexColor[3], 1, "blue tint when out of mana")
	M.Fire("ACTION_RANGE_CHECK_UPDATE", 197, false, true)
	eq(button.fc.icon.calls.SetVertexColor[1], 0.9, "red tint when out of range")

	M.actions[197] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", 197)
	eq(button.fc.icon:GetAlpha(), 0, "emptied")
	eq(button.fc.cooldown.__cooldown, nil, "cooldown cleared")
end)

test("the face badge shows only on the held set", function()
	Load()
	M.actions[197] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 197)
	local badge = M.frames.FreeControlButton2_5.fc.badge
	eq(badge:IsShown(), false, "not held")
	M.KeyDown("PADRTRIGGER")
	eq(badge:IsShown(), true, "held")
	M.KeyUp("PADRTRIGGER")
	eq(badge:IsShown(), false, "released")
end)

test("a no-trigger button can be turned into an action slot", function()
	Load()
	ns.db.roles[5] = "action"
	ns.RequestRefresh()
	eq(Slots(0), "181 182 183 184 F1-5 - - -", "independent slot")
	eq(Binding("PAD3"), "click:FreeControlKey0_5", "X now presses that slot")
	truthy(M.frames.FreeControlButton0_5:IsShown(), "action button shown")
	eq(ns.Buttons.role[5]:IsShown(), false, "stand-in hidden")
	M.Tap("PAD3")
	eq(Used(), "", "empty slot casts nothing")
	eq(#M.direct, 0, "no direct action either")

	ns.db.page = 3
	ns.RequestRefresh()
	eq(Slots(0), "237 238 239 240 F3-5 - - -", "independent slot on page 3")
	eq(Slots(3), "257 258 259 260 261 262 263 264", "page 3 LT+RT set keeps its own slots")
end)

test("stance set swaps slots with the stance, in combat", function()
	Load({ stanceSet = "lt" })
	-- before the client has evaluated the drivers the buttons already point at the plain slots
	eq(M.frames.FreeControlKey1_1:GetAttribute("action"), 185, "key button has a slot straight away")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "and so does the picture")
	M.RunDrivers()
	eq(Slots(1), "185 186 187 188 189 190 191 192", "no stance")
	M.EnterCombat()
	M.bonusbar = 2
	M.RunDrivers()
	eq(Slots(1), "273 274 275 276 277 278 279 280", "stance 2")
	eq(M.frames.FreeControlKey1_1:GetAttribute("action"), 273, "the key button follows")
	M.KeyDown("PADLTRIGGER")
	M.Tap("PADDLEFT")
	eq(Used(), "273", "casts the stance slot")
	M.KeyUp("PADLTRIGGER")
	M.bonusbar = 0
	M.RunDrivers()
	eq(Slots(1), "185 186 187 188 189 190 191 192", "back out of stance")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "other sets untouched")
	M.LeaveCombat()
end)

test("stance set 'auto' follows the Gamepad options choice", function()
	M.cvars.GamepadStanceBarOverride = "3" -- page 1, right bar
	Load()
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set swaps")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "left set does not")
	eq(Slots(0), "181 182 183 184 - - - -", "nor does the D-pad: a Rogue needs one changing set")
	eq(Printed("Druid"), false, "and is told nothing about forms")
end)

-- What a Druid's bar shows in each form, with everything on automatic.
local CASTER = { [0] = "181 182 183 184 - - - -", "185 186 187 188 189 190 191 192", "193 194 195 196 197 198 199 200", "201 202 203 204 205 206 207 208" }

test("a Druid's right set, left set and D-pad all change with the form, and the rest stays", function()
	M.class = "DRUID"
	Load()
	M.RunDrivers()
	for set = 0, 3 do eq(Slots(set), CASTER[set], "caster form, set " .. set) end
	M.bonusbar = 1 -- Cat
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set: the controller's own Cat slots, as before")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set: the first eight slots of the game's own Cat bar")
	eq(Slots(0), "81 82 83 84 - - - -", "D-pad: the last four of them")
	eq(Slots(3), CASTER[3], "the both-triggers set is the same in every form")
	M.bonusbar = 3 -- Bear
	M.RunDrivers()
	eq(Slots(2), "281 282 283 284 285 286 287 288", "right set in Bear")
	eq(Slots(1), "97 98 99 100 101 102 103 104", "left set in Bear")
	eq(Slots(0), "105 106 107 108 - - - -", "D-pad in Bear")
	M.bonusbar = 5
	M.RunDrivers()
	eq(Slots(1), "121 122 123 124 125 126 127 128", "the fifth stance bar has slots too")
	eq(Slots(0), "129 130 131 132 - - - -", "for both groups")
	M.bonusbar = 0
	M.RunDrivers()
	for set = 0, 3 do eq(Slots(set), CASTER[set], "back in caster form, set " .. set) end
end)

test("a Druid changes form in a fight and every changing button casts the form's slot", function()
	M.class = "DRUID"
	Load()
	M.EnterCombat()
	M.bonusbar = 1
	M.RunDrivers()
	M.Tap("PADDLEFT")
	M.KeyDown("PADLTRIGGER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADLTRIGGER")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PAD1")
	M.KeyUp("PADRTRIGGER")
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADRTRIGGER")
	M.KeyUp("PADLTRIGGER")
	eq(Used(), "81,73,272,201", "D-pad, left set and right set use the Cat slots; the both-triggers set its own")
	M.LeaveCombat()
end)

test("a Druid's first changing set is the one the Gamepad options name, when that is a trigger set", function()
	M.class = "DRUID"
	M.cvars.GamepadStanceBarOverride = "2" -- page 1, left bar
	Load()
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(1), "265 266 267 268 269 270 271 272", "left set gets the controller's Cat slots")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "and the right set the game's own Cat bar")
end)

test("a Druid whose Gamepad options name no usable set still gets all three", function()
	M.class = "DRUID"
	M.cvars.GamepadStanceBarOverride = "4" -- page 1, bottom bar: the both-triggers set
	Load()
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set")
	eq(Slots(0), "81 82 83 84 - - - -", "D-pad")
	eq(Slots(3), CASTER[3], "the both-triggers set is left alone: something has to stay")
	M.cvars.GamepadStanceBarOverride = "1" -- none
	ns.RequestRefresh()
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "the same with the Gamepad option set to none")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "both sets")
end)

test("any class can ask for two changing sets, or two and the D-pad", function()
	Load({ stanceSet = "ltrt" })
	SlashCmdList.FREECONTROL("stance ltrt")
	truthy(Printed("Changes with your stance or form: RT set and LT set, on page 1%."), "two sets, in words, and the page they change on")
	M.bonusbar = 2
	M.RunDrivers()
	eq(Slots(2), "273 274 275 276 277 278 279 280", "right set")
	eq(Slots(1), "85 86 87 88 89 90 91 92", "left set")
	eq(Slots(0), CASTER[0], "D-pad stays")
	SlashCmdList.FREECONTROL("stance all")
	truthy(Printed("Changes with your stance or form: RT set, LT set and the D%-pad, on page 1%."), "the command says what changes now")
	M.RunDrivers()
	eq(Slots(0), "93 94 95 96 - - - -", "D-pad joins in")
	SlashCmdList.FREECONTROL("stance none")
	truthy(Printed("Changes with your stance or form: nothing%."), "and when nothing does")
	eq(#M.drivers, 0, "no driver is left behind")
	for set = 0, 3 do eq(Slots(set), CASTER[set], "everything back on its plain slot, set " .. set) end
	M.printed = {}
	SlashCmdList.FREECONTROL("stance sideways")
	eq(ns.db.stanceSet, "none", "a choice that does not exist changes nothing")
	truthy(Printed("/fc stance auto"), "and brings up the help")
end)

test("only D-pad buttons that are action slots change with the stance", function()
	local roles = { "cmd:TARGETNEARESTENEMY", "action", "action", "action", "action", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ stanceSet = "all", roles = roles })
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(0), "- 82 83 84 F1-5 - - -", "D-pad Left runs a command and X is a plain slot; neither changes")
	eq(Binding("PADDLEFT"), "cmd:TARGETNEARESTENEMY", "the command button still runs its command")
end)

test("a Druid is told once which buttons change with the form", function()
	M.class = "DRUID"
	Load()
	truthy(Printed("Druid: RT set, LT set and the D%-pad change with your form on page 1"), "said at the first login on a Druid")
	truthy(Printed("The LT %+ RT set, the face buttons and the other pages stay the same in every form"), "with where to put the shapeshifts")
	M.printed = {}
	M.Fire("PLAYER_LOGIN")
	eq(Printed("Druid"), false, "only once")
end)

test("a Druid who chose the changing sets by hand is not told what automatic does", function()
	M.class = "DRUID"
	Load({ stanceSet = "all" })
	eq(Printed("Druid"), false, "nothing said")
	eq(ns.db.stanceNoteShown, false, "and it is kept for when they go back to automatic")
	SlashCmdList.FREECONTROL("stance rt")
	M.bonusbar = 1
	M.RunDrivers()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "the one set they chose changes")
	eq(Slots(1), CASTER[1], "and the left set does not, Druid or not")
	eq(Slots(0), CASTER[0], "nor the D-pad")
end)

test("the settings page offers every stance choice", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local button
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Automatic" then button = frame end
	end
	truthy(button, "the button showing the current choice")
	local seen, labels = {}, {}
	for _ = 1, #ns.Layout.STANCE_CHOICES do
		button:GetScript("OnClick")(button)
		seen[#seen + 1] = ns.db.stanceSet
		labels[#labels + 1] = button:GetText()
	end
	eq(table.concat(seen, " "), "none lt rt both ltrt all auto", "stepping through them reaches every choice the addon accepts")
	eq(table.concat(labels, " | "), "Nothing | Left trigger set | Right trigger set | Both triggers set | Left and right sets | Left, right and D-pad | Automatic", "each with a name")
end)

test("settings changed in combat wait for the fight to end", function()
	Load()
	M.EnterCombat()
	ns.db.roles[6] = "cmd:TARGETNEARESTENEMY"
	eq(ns.RequestRefresh(), false, "queued")
	eq(Binding("PAD4"), "click:FreeControlMouse", "not applied yet")
	M.LeaveCombat()
	eq(Binding("PAD4"), "cmd:TARGETNEARESTENEMY", "applied after combat")
end)

test("switching off hands everything back, switching on restores it", function()
	M.cvars.GamePadEnable = "0" -- a player who had controller input switched off
	Load()
	eq(M.cvars.GamePadEnable, "1", "controller input on")
	eq(M.cvars.SoftTargetInteract, "3", "interact key on")
	eq(M.cvars.interactKeyWarningTutorial, "1", "and the game's tip about binding an Interact key marked as read")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "gamepad reach")
	eq(M.cvars.GamePadEmulateShift, "none", "left trigger no longer stands in for Shift")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.interactKeyWarningTutorial, "0", "the tip is the player's to read again")
	eq(next(M.bindings), nil, "no bindings left")
	eq(M.frames.FreeControlBar:IsShown(), false, "bar hidden")
	eq(M.cvars.GamePadEnable, "0", "controller input back to the player's value")
	eq(M.cvars.SoftTargetInteract, "1", "interact key back")
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "reach back")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "Shift stand-in back")
	for slot, refs in pairs(M.rangeRefs) do eq(refs, 0, "range checks released for slot " .. slot) end
	eq(#M.drivers, 0, "no drivers left")

	SlashCmdList.FREECONTROL("on")
	eq(Binding("PAD1"), "cmd:JUMP", "bound again")
	truthy(M.frames.FreeControlBar:IsShown(), "bar back")
	eq(M.cvars.GamePadEnable, "1", "controller input on again")
	eq(M.rangeRefs[185], 1, "range checks asked for again, once")
end)

test("logging out restores the player's console variables, but not ones they changed since", function()
	M.cvars.GamePadEnable = "0"
	Load()
	M.cvars.SoftTargetInteractArc = "2" -- the player changed it mid-session
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadEnable, "0", "restored")
	eq(M.cvars.SoftTargetInteract, "1", "restored")
	eq(M.cvars.interactKeyWarningTutorial, "0", "restored")
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "restored, though the client reformats the number")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "restored")
	eq(M.cvars.SoftTargetInteractArc, "2", "the player's newer choice stands")
	eq(next(ns.db.cvarBackup), nil, "nothing left to restore")
end)

test("the game's tip about binding an Interact key stays away while FreeControl has Interact on, and is the player's again without it", function()
	Load()
	eq(M.cvars.SoftTargetInteract, "3", "Interact on, by a controller button the game's tip does not count")
	eq(M.cvars.interactKeyWarningTutorial, "1", "so the tip is marked as read")
	ns.db.softInteract = false
	ns.Refresh()
	eq(M.cvars.SoftTargetInteract, "1", "Interact left to the game")
	eq(M.cvars.interactKeyWarningTutorial, "0", "and the tip with it")
	ns.db.softInteract = true
	ns.Refresh()
	eq(M.cvars.interactKeyWarningTutorial, "1", "on again")
end)

test("a player who closed the game's Interact tip themselves keeps it closed", function()
	M.cvars.interactKeyWarningTutorial = "1"
	Load()
	eq(ns.db.cvarBackup.interactKeyWarningTutorial, nil, "nothing to put back")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.interactKeyWarningTutorial, "1", "it stays closed")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.interactKeyWarningTutorial, "1", "also after logging out")
end)

test("a client without the tip's console variable is left alone", function()
	M.cvars.interactKeyWarningTutorial = nil
	Load()
	eq(M.cvars.interactKeyWarningTutorial, nil, "nothing was set")
	truthy(ns.CVars.missing.interactKeyWarningTutorial, "and the status report can say it is missing")
	eq(M.cvars.SoftTargetInteract, "3", "the rest is applied")
end)

test("a console variable the player already had on is left alone", function()
	M.cvars.GamePadEnable = "1"
	Load()
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadEnable, "1", "still on")
end)

-- The game marks two of FreeControl's console variables "secure": an addon may not change them
-- while a fight is on, and a change asked for then is refused without an error.
test("leaving the game in the middle of a fight asks nothing the game refuses, and keeps what is owed", function()
	Load()
	eq(M.cvars.SoftTargetInteract, "3", "Interact on")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "with the wider reach")
	M.gameCVarRule = true
	M.EnterCombat()
	M.Fire("PLAYER_LOGOUT") -- a reload of the interface, or the game closed, with the fight still on
	eq(#M.refusedCVars, 0, "nothing was asked that the game refuses: " .. table.concat(M.refusedCVars, ", "))
	eq(#ns.GetProblems(), 0, "so there is no refusal to report")
	eq(M.cvars.SoftTargetInteract, "3", "a guarded variable stays as it is: it cannot be put back now")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "the other too")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "and the player's own value is not forgotten")
	eq(ns.db.cvarBackup.SoftTargetInteractRange, "10.000000", "neither is this one")
	eq(ns.db.cvarApplied.SoftTargetInteract, "3", "nor what it was changed to")
	eq(M.cvars.interactKeyWarningTutorial, "0", "a variable the game does not guard goes back as before")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "all of them")
	eq(ns.db.cvarBackup.GamePadEmulateShift, nil, "with nothing left owing")

	-- The next login, out of the fight. The game kept the two as they were left.
	M.combat = false
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	eq(M.cvars.SoftTargetInteract, "3", "still on")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "and the player's own value is still known")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.SoftTargetInteract, "1", "so switching FreeControl off puts it back")
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "and the reach")
	eq(next(ns.db.cvarBackup), nil, "nothing left to restore")
	eq(#ns.GetProblems(), 0, "and the game refused nothing on the way")
end)

test("a guarded console variable is not changed in a fight, and is when the fight ends", function()
	Load()
	M.gameCVarRule = true
	M.EnterCombat()
	ns.db.interactReach = false -- the wider reach is switched off: the variable is to go back
	ns.db.frontTargeting = true -- and one the game does not guard is to change
	ns.CVars:Apply()
	eq(#M.refusedCVars, 0, "the game was asked nothing it refuses")
	eq(M.cvars.SoftTargetInteractRange, "20.000000", "the guarded one waits")
	eq(ns.db.cvarBackup.SoftTargetInteractRange, "10.000000", "with the player's own value kept")
	eq(M.cvars.SoftTargetEnemyArc, "1", "the other is changed at once")
	truthy(ns.CVars.waiting.SoftTargetInteractRange, "and the wait is noted")
	local said = false
	for _, line in ipairs(ns.CVars:Describe()) do
		said = said or line:find("SoftTargetInteractRange = 20.000000 .*a change waits for the fight to end") ~= nil
	end
	truthy(said, "the status says what is waiting")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetInteractRange, "10.000000", "the fight is over: it goes back")
	eq(ns.CVars.waiting.SoftTargetInteractRange, nil, "nothing waits any more")
	eq(ns.db.cvarBackup.SoftTargetInteractRange, nil, "and nothing is owed")
	eq(#ns.GetProblems(), 0, "no refusal in all of it")
end)

test("a guarded console variable that is to be set in a fight waits too", function()
	Load({ softInteract = false })
	eq(M.cvars.SoftTargetInteract, "1", "Interact left to the game")
	M.gameCVarRule = true
	M.EnterCombat()
	ns.db.softInteract = true
	ns.CVars:Apply()
	eq(#M.refusedCVars, 0, "the game was asked nothing it refuses")
	eq(M.cvars.SoftTargetInteract, "1", "not set in the fight")
	eq(ns.db.cvarBackup.SoftTargetInteract, nil, "and nothing is noted as changed")
	eq(ns.db.cvarApplied.SoftTargetInteract, nil, "since nothing was")
	eq(M.cvars.interactKeyWarningTutorial, "1", "what the game does not guard is set")
	truthy(ns.CVars.waiting.SoftTargetInteract, "the wait is noted")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetInteract, "3", "set when the fight ends")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "with the player's own value noted then")
	eq(ns.CVars.waiting.SoftTargetInteract, nil, "and nothing waits any more")
end)

test("the game is asked which console variables it guards, and its answer counts beside the two known ones", function()
	M.guardedCVars.SoftTargetEnemyArc = true -- a later build guards one more
	Load()
	M.gameCVarRule = true
	M.EnterCombat()
	ns.db.frontTargeting = true
	ns.CVars:Apply()
	eq(#M.refusedCVars, 0, "it is not asked for in a fight")
	eq(M.cvars.SoftTargetEnemyArc, "2", "and waits")
	M.LeaveCombat()
	eq(M.cvars.SoftTargetEnemyArc, "1", "until the fight ends")
	local said = false
	for _, line in ipairs(ns.CVars:Describe()) do
		said = said or line:find("SoftTargetEnemyArc = 1 .*the game lets no addon change it in a fight") ~= nil
	end
	truthy(said, "the status marks the guarded ones")
end)

test("a client that does not say which console variables it guards has the two known ones held all the same", function()
	M.noCVarInfo = true
	Load()
	M.gameCVarRule = true
	M.EnterCombat()
	M.Fire("PLAYER_LOGOUT")
	eq(#M.refusedCVars, 0, "nothing the game refuses was asked")
	eq(ns.db.cvarBackup.SoftTargetInteract, "1", "the player's own value is kept")
	C_CVar = nil -- or has no such question at all
	M.Fire("PLAYER_LOGOUT")
	eq(#M.refusedCVars, 0, "the same")
end)

test("a console variable the game does not take a change of is marked in the status", function()
	M.deafCVars.GamePadCursorCentering = true
	M.cvars.GamePadCursorCentering = "1"
	Load()
	eq(M.cvars.GamePadCursorCentering, "1", "the game left it as it was")
	truthy(ns.CVars.untaken.GamePadCursorCentering, "which is noted")
	local said = false
	for _, line in ipairs(ns.CVars:Describe()) do
		said = said or line:find("GamePadCursorCentering = 1 .*the game did not take the last change") ~= nil
	end
	truthy(said, "and said")
	M.deafCVars.GamePadCursorCentering = nil
	ns.Refresh()
	eq(M.cvars.GamePadCursorCentering, "0", "asked again the next time the settings are applied")
	eq(ns.CVars.untaken.GamePadCursorCentering, nil, "and taken: the mark is gone")
end)

test("a button's name in other letters is the same button: nothing is changed and nothing owed", function()
	M.cvars.GamePadCursorLeftClick = "padlstick"
	Load()
	eq(M.cvars.GamePadCursorLeftClick, "padlstick", "left as the player has it")
	eq(ns.db.cvarBackup.GamePadCursorLeftClick, nil, "with nothing to put back")
end)

test("each console variable is changed under its own name, for a report of a refusal", function()
	Load({ softInteract = false })
	local taken = SetCVar -- a game that refuses two of them out of a fight too, for a reason of its own
	local refuses = { SoftTargetInteract = true }
	function SetCVar(name, value)
		if refuses[name] then
			return M.Refuse()
		end
		return taken(name, value)
	end
	ns.db.softInteract = true
	ns.Refresh()
	local refusal = ns.GetProblems()[1].refusal
	eq(refusal.step, "setting SoftTargetInteract to 3", "the refusal names the variable and the value")
	truthy(refusal.where:find("CVars%.lua:%d+"), "and the line that asked: " .. tostring(refusal.where))
	truthy(ns.CVars.untaken.SoftTargetInteract, "the status marks it as not taken")
	eq(M.cvars.interactKeyWarningTutorial, "1", "the others were set")
	refuses.interactKeyWarningTutorial = true
	ns.db.softInteract = false
	ns.Refresh()
	eq(#ns.GetProblems(), 2, "one that cannot be put back is another refusal")
	eq(ns.GetProblems()[2].refusal.step, "putting interactKeyWarningTutorial back to 0", "named as what it is")
end)

test("stays idle while Blizzard's Gamepad UI mode is on", function()
	M.gamepadUI = true
	Load()
	eq(ns.IsBuilt(), false, "nothing built")
	eq(next(M.bindings), nil, "nothing bound")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "console variables untouched")
	eq(M.cvars.SoftTargetInteract, "1", "console variables untouched")
	truthy(Printed("Gamepad UI mode is on"), "says why")
end)

test("falls back to the regular action bars when there are no controller slots", function()
	C_GamepadUI = nil
	Load()
	eq(ns.Layout.GetSlotSource(), "bars", "source")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "LT set on the Bottom Left bar")
	eq(Slots(2), "49 50 51 52 53 54 55 56", "RT set on the Bottom Right bar")
	eq(Slots(3), "25 26 27 28 29 30 31 32", "LT+RT set on the Right bar")
	eq(Slots(0), "37 38 39 40 - - - -", "no-trigger set on the Left bar")
end)

test("with the regular action bars as the slots, automatic leaves every stance alone", function()
	M.class = "DRUID"
	Load({ slotSource = "bars" })
	eq(#ns.Layout.GetStanceGroups(), 0, "nothing changes with the stance")
	eq(#M.drivers, 0, "no drivers")
	M.ShapeshiftTo("Cat Form")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the left set stays on the Bottom Left bar")
	eq(Slots(0), "37 38 39 40 - - - -", "and the D-pad on the Left bar")
	eq(Printed("Druid:"), false, "and a Druid is not told otherwise")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Changes with your stance or form %(setting: auto%): nothing"), "status says so")
end)

test("with the regular action bars as the slots, a set asked for by hand changes, and the D-pad can join it", function()
	Load({ slotSource = "bars", stanceSet = "rt" })
	M.EnterCombat()
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "the right set shows the first eight slots the game's own bar has in the stance")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the left set stays")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PAD1")
	M.KeyUp("PADRTRIGGER")
	eq(Used(), "80", "and the key casts from there")
	M.ShapeshiftTo(nil)
	eq(Slots(2), "49 50 51 52 53 54 55 56", "back on the Bottom Right bar outside the stance")
	M.LeaveCombat()
	SlashCmdList.FREECONTROL("stance all")
	truthy(Printed("Changes with your stance or form: RT set and the D%-pad%."), "one set and the D-pad: there is nowhere to keep a second set, and no page to name")
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "the set")
	eq(Slots(0), "81 82 83 84 - - - -", "and the D-pad: the last four of the twelve")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the other trigger set has nowhere to keep a stance's actions, and stays")
end)

test("a client without the controller's stance bars still changes one set, kept in the game's own stance slots", function()
	M.lastGamepadSlot = 264
	Load({ stanceSet = "lt" })
	eq(ns.Layout.HasGamepadSlots(), true, "pages usable")
	eq(ns.Layout.HasStanceSlots(), false, "stance bars not")
	M.ShapeshiftTo("Stealth")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "the set changes, in the regular action bar's slots for the stance")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "the other set does not")
	SlashCmdList.FREECONTROL("stance all")
	eq(Slots(2), "73 74 75 76 77 78 79 80", "asked for everything: the first set takes those slots")
	eq(Slots(0), "81 82 83 84 - - - -", "the D-pad the last four")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "and the second set, with nowhere to go, stays")
end)

test("dragging the handle moves the bar, and its centre stays put when the scale changes", function()
	Load()
	local mover, bar = nil, M.frames.FreeControlBar
	SlashCmdList.FREECONTROL("unlock")
	mover = ns.Bars.mover
	truthy(mover:IsShown(), "handle shown")
	eq(mover.__calls.SetSize[1], 760, "handle covers the bar")
	mover:GetScript("OnDragStart")(mover)
	truthy(mover.__moving, "the handle is what moves")
	mover.__center = { 900, 400 }
	mover:GetScript("OnUpdate")(mover)
	eq(bar.__calls.SetPoint[4], 100, "the bar follows during the drag (screen is 1600 wide)")
	mover:GetScript("OnDragStop")(mover)
	eq(mover.__moving, false, "dropped")
	eq(ns.db.point[1], 100, "x from the bottom-centre")
	eq(ns.db.point[2], 400, "y")
	SlashCmdList.FREECONTROL("scale 2")
	eq(bar.__calls.SetPoint[4], 50, "offset divided by the scale")
	eq(bar.__calls.SetPoint[5], 200, "offset divided by the scale")
	eq(mover.__calls.SetSize[1], 1520, "handle grows with the bar")
	eq(mover.__calls.SetPoint[4], 100, "handle stays in screen units")
	SlashCmdList.FREECONTROL("lock")
	eq(mover:IsShown(), false, "handle hidden")
end)

test("a drag is ended when combat starts", function()
	Load()
	SlashCmdList.FREECONTROL("unlock")
	local mover = ns.Bars.mover
	mover:GetScript("OnDragStart")(mover)
	mover.__center = { 700, 350 }
	M.EnterCombat()
	eq(mover.__moving, false, "stopped")
	eq(mover:IsShown(), false, "handle hidden in combat")
	eq(ns.db.point[1], -100, "where it was dropped is kept")
	M.LeaveCombat()
	truthy(mover:IsShown(), "handle back after combat")
end)

test("if the client is already locked down when combat is announced, the bar catches up afterwards", function()
	Load()
	SlashCmdList.FREECONTROL("unlock")
	local mover, bar = ns.Bars.mover, M.frames.FreeControlBar
	mover:GetScript("OnDragStart")(mover)
	mover.__center = { 700, 350 }
	M.combat = true -- lockdown first, then the event: nothing protected may be touched now
	M.Fire("PLAYER_REGEN_DISABLED")
	eq(mover:IsShown(), false, "handle hidden")
	eq(bar.__calls.SetPoint[4], 0, "bar not moved during the fight")
	M.LeaveCombat()
	eq(bar.__calls.SetPoint[4], -100, "bar moved once it ended")
end)

test("slash commands", function()
	Load()
	SlashCmdList.FREECONTROL("page 2")
	eq(Slots(1), "213 214 215 216 217 218 219 220", "page 2")
	SlashCmdList.FREECONTROL("slots bars")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "bars")
	SlashCmdList.FREECONTROL("key lt PADLSHOULDER")
	eq(Binding("PADLSHOULDER"), "click:FreeControlTrigger1", "left trigger moved")
	eq(Binding("PADLTRIGGER"), nil, "old key released")
	SlashCmdList.FREECONTROL("key 8 SPACE")
	eq(Binding("SPACE"), "cmd:JUMP", "slot key moved")
	SlashCmdList.FREECONTROL("")
	eq(M.opened[1], "FreeControl", "opens the settings page")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("State: active"), "status prints")
	SlashCmdList.FREECONTROL("nonsense")
	truthy(Printed("/fc status"), "help prints")
end)

test("the settings page builds and reflects the saved settings", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	truthy(panel.built, "built on first show")
	ns.db.scale = 1.5
	ns.Options:Sync()
end)

local function Problem(pattern)
	for _, problem in ipairs(ns.Bindings:FindProblems()) do
		if problem:find(pattern) then return true end
	end
	return false
end

test("status points out a key used twice", function()
	Load({ modKeys = { "PAD1", "PADRTRIGGER" } })
	truthy(Problem("PAD1 is set for both"), "names the key")
end)

test("status says so when a trigger is still the game's mouse-click button", function()
	Load()
	eq(Problem("mouse%-click button"), false, "not by default: FreeControl moves the clicks to the stick clicks")
	SlashCmdList.FREECONTROL("click left game")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "left to the game, the client's own RT is back")
	truthy(Problem("PADRTRIGGER is also the controller's mouse%-click button"), "and status points it out")
end)

test("saved settings that make no sense are replaced by defaults", function()
	Load({ page = 9, scale = "big", roles = { "action", "action", "action", "action", "explode" }, keys = { 5 }, stanceSet = "every" })
	eq(ns.db.stanceSet, "auto", "stance sets")
	eq(ns.db.page, 1, "page")
	eq(ns.db.scale, 1, "scale")
	eq(ns.db.roles[5], "cmd:INTERACTTARGET", "role")
	eq(ns.db.keys[1], "PADDLEFT", "key")
end)

test("pressing Y while playing with the controller brings out a pointer that can be seen", function()
	Load()
	M.Tap("PADDUP") -- the player has been using the controller: the client is in camera mode
	eq(M.freeLook, true, "camera mode, in which the pointer is hidden")
	M.Tap("PAD4")
	eq(M.cursorControl, true, "the stick steers the pointer")
	eq(M.freeLook, false, "and camera mode was ended, which 1.2.0 did not do")
	eq(table.concat(M.pointerCalls, ", "), "camera false, pointer true", "in that order")
	eq(M.PointerVisible(), true, "so the pointer is there to see")
	M.pointerCalls = {}
	M.Tap("PAD4")
	eq(M.cursorControl, false, "pressed again: the pointer is away")
	eq(M.freeLook, true, "and the right stick is the camera's again at once")
	eq(table.concat(M.pointerCalls, ", "), "pointer false, camera true", "in the reverse order")
end)

test("switching FreeControl off forgets a request the game had not answered", function()
	Load()
	M.refuseCursor = 1
	M.Tap("PAD4")
	SlashCmdList.FREECONTROL("off")
	M.Advance(1)
	SlashCmdList.FREECONTROL("on")
	M.Advance(1)
	eq(M.cursorControl, false, "no pointer pops out later")
	eq(ns.Mouse:GetHistory().retried, 0, "because nothing was asked a second time")
end)

test("the mouse button acts once for a press, however long it is held", function()
	Load()
	local button = M.frames.FreeControlMouse
	eq(button.__clicks.down and button.__clicks.up, true, "it hears the press and the release, as the triggers do")
	M.KeyDown("PAD4")
	eq(M.PointerVisible(), true, "out on the press")
	M.Advance(0.5)
	M.KeyUp("PAD4")
	eq(M.PointerVisible(), true, "and the release does not put it away again")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "nor undo the click buttons")
	eq(ns.Mouse:GetHistory().presses, 1, "one press counted")
end)

test("the Key Bindings screen gets the four page buttons and nothing else", function()
	Load()
	eq(BINDING_NAME_FREECONTROL_TOGGLECURSOR, nil, "no binding for the mouse button: the addon binds that itself")
	eq(ns.ToggleCursor, nil, "and no function for one to call")
	local names = {}
	for name in ReadFile("FreeControl/Bindings.xml"):gmatch('<Binding name="([^"]+)"') do
		names[#names + 1] = name
		truthy(M.frames[name:match("^CLICK (%w+):LeftButton$")], "a click on a button that exists: " .. name)
		truthy(_G["BINDING_NAME_" .. name], "with a name to show: " .. name)
	end
	table.sort(names)
	eq(table.concat(names, " | "), "CLICK FreeControlPageHold2:LeftButton | CLICK FreeControlPageHold3:LeftButton | CLICK FreeControlPageNext:LeftButton | CLICK FreeControlPagePrev:LeftButton", "two holds and two arrows")
	eq(GetBindingName(ns.Bindings.PAGE_COMMANDS.next), "FreeControl: next page", "named")
	eq(GetBindingName(ns.Bindings.PAGE_COMMANDS.prev), "FreeControl: previous page", "both of them")
end)

test("/fc mouse typed with a real mouse in hand does not throw the game into camera mode", function()
	Load()
	SlashCmdList.FREECONTROL("mouse")
	eq(M.PointerVisible(), true, "out")
	M.Advance(0.02)
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "the clicks follow")
	SlashCmdList.FREECONTROL("mouse")
	eq(M.cursorControl, false, "away")
	eq(M.freeLook, false, "without handing the camera to a controller nobody is holding")
	M.Advance(0.02)
	eq(Binding("PADLSTICK"), nil, "and the clicks are handed back")
end)

test("a request the game ignores is made once more", function()
	Load()
	M.refuseCursor = 1
	M.Tap("PAD4")
	eq(M.cursorControl, false, "ignored the first time")
	M.Advance(0.2)
	eq(M.cursorControl, false, "given a moment")
	M.Advance(0.3)
	eq(M.PointerVisible(), true, "asked again, and this time it came")
	M.Advance(0.02)
	local history = ns.Mouse:GetHistory()
	eq(history.retried, 1, "noted")
	eq(history.came, 1, "as having come out")
	eq(history.last, "came out on the second request", "in words")
	eq(Printed("did not bring"), false, "and nothing to complain about")
	M.Advance(2)
	eq(history.asked, 1, "nothing is asked for again once it is out")
end)

test("if the game never brings the pointer out, that is said once and the click buttons are handed back", function()
	Load()
	M.refuseCursor = 99
	M.Tap("PAD4")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "the press bound the click buttons")
	M.Advance(0.5)
	M.Advance(0.5)
	eq(M.cursorControl, false, "still no pointer")
	truthy(Printed("The game did not bring the mouse pointer out%. Type /fc status"), "said, with what to do")
	eq(Binding("PADLSTICK"), nil, "and the stick clicks are the player's own again")
	eq(ns.Mouse:GetHistory().refused, 1, "counted")
	local lines = #M.printed
	M.Tap("PAD4")
	M.Advance(0.5)
	M.Advance(0.5)
	eq(#M.printed, lines, "not said a second time")
	eq(ns.Mouse:GetHistory().refused, 2, "though it is counted")
	M.Advance(5)
	eq(ns.Mouse:GetHistory().asked, 2, "and it does not keep asking")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("mouse button pressed 2 times, pointer asked for 2 times, came out 0, needed a second request 2, never came 2%. Last: the game did not bring it out"), "status has the whole story")
end)

test("a pointer the player puts away before the game answered is not asked for again", function()
	Load()
	M.refuseCursor = 1
	M.Tap("PAD4")
	SlashCmdList.FREECONTROL("mouse") -- the pointer is not out, so this asks for it too
	eq(M.cursorControl, true, "out")
	SlashCmdList.FREECONTROL("mouse")
	eq(M.cursorControl, false, "away")
	M.Advance(1)
	eq(M.cursorControl, false, "and it stays away")
	eq(ns.Mouse:GetHistory().retried, 0, "no second request for something that was taken back")
end)

test("a client that cannot say whether it is in camera mode still gets its pointer", function()
	SetGamePadFreeLook, IsGamePadFreelookEnabled, IsUsingGamepad, IsUsingMouse = nil, nil, nil, nil
	Load()
	M.Tap("PAD4")
	eq(M.cursorControl, true, "out")
	M.Advance(0.02)
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Controller steers the camera: this client does not say%. Using the controller: this client does not say"), "and status says what it cannot know")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "away")
end)

local function Clicks()
	local out = {}
	for i, click in ipairs(M.clicks) do out[i] = click[1] .. "/" .. click[2] end
	return table.concat(out, ",")
end

local function Commands()
	local out = {}
	for i, command in ipairs(M.commands) do out[i] = command[1] .. "/" .. command[2] end
	return table.concat(out, ",")
end

local OLD_ROLES = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "pass", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }

-- A setup saved by a version before 1.3, in which Y was left to the player's own key binding.
local function OldSetup(more)
	local saved = { introShown = true, roles = { unpack(OLD_ROLES) } }
	for key, value in pairs(more or {}) do saved[key] = value end
	return saved
end

-- A setup in which the player has taken the mouse button off the bar again, after being given it.
local function NoMouseButton(more)
	local saved = OldSetup(more)
	saved.mouseStep = 2
	return saved
end

test("a new setup has the mouse pointer on Y", function()
	Load()
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "new setup")
	eq(ns.Mouse:GetBarButtonName(), "Y", "found by name")
	eq(Printed("New:"), false, "and it is not told what is new")
end)

test("a setup from before 1.3 gets the mouse button on Y, bound by the addon, and is told once", function()
	M.userBindings = { PAD4 = "FREECONTROL_TOGGLECURSOR" } -- what 1.2 asked the player to set up
	Load(OldSetup({ mouseTipShown = true }))
	eq(ns.db.mouseTipShown, nil, "a leftover of 1.2 is cleared out of the saved settings")
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "Y is the mouse button now")
	eq(Binding("PAD4"), "click:FreeControlMouse", "and FreeControl binds it, over whatever was there")
	truthy(Printed("New: Y is now the mouse button%. Press it and the right stick steers a mouse pointer; Left stick click is the left click and Right stick click is the right click"), "told what it does")
	truthy(Printed("To give Y another job, click it on the bar"), "and how to undo it")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "it works straight away")
	M.Tap("PAD4")
	local saved = FreeControlDB
	M.printed = {}
	saved.roles[6] = "pass" -- the player takes it off again
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	eq(saved.roles[6], "pass", "which is respected from then on")
	eq(Printed("New:"), false, "and nothing is said again")
end)

test("a Y that had another job becomes the mouse button too, once, and chat says what it was", function()
	local roles = { unpack(OLD_ROLES) }
	roles[6] = "cmd:TARGETNEARESTENEMY"
	Load(OldSetup({ roles = roles }))
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "Y is the mouse button")
	eq(Binding("PAD4"), "click:FreeControlMouse", "and is bound as one")
	truthy(Printed("New: Y is now the mouse button%. Press it and the right stick steers a mouse pointer"), "told")
	truthy(Printed("It was \"Target nearest enemy\" before: to put that back, click Y on the bar%."), "with what it was and how to get it back")
	local saved = FreeControlDB
	M.printed = {}
	saved.roles[6] = "cmd:TARGETNEARESTENEMY" -- the player puts it back
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	eq(saved.roles[6], "cmd:TARGETNEARESTENEMY", "and from then on their choice stands")
	eq(Printed("New:"), false, "with nothing more said")
end)

test("a Y that was an action slot becomes the mouse button, and what was in the slot is kept", function()
	local roles = { unpack(OLD_ROLES) }
	roles[6] = "action"
	FreeControlFaces = { ["F1-6"] = { kind = "spell", id = 635 } }
	Load(OldSetup({ roles = roles }))
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "Y is the mouse button")
	truthy(Printed("It was an action slot before, and what was in it is still there: to put that back, click Y on the bar%."), "told")
	eq(#M.picked + #M.placed, 0, "nothing was moved out of the slot")
	ns.db.roles[6] = "action"
	ns.RequestRefresh()
	eq(ns.Buttons:GetSlot(0, 6), "F1-6", "switched back, it shows the same slot")
	eq(M.frames.FreeControlButton0_6.fc.hasAction, true, "with its action")
end)

test("a setup that 1.3.0 left without a mouse button, because Y had a job, gets one now", function()
	local roles = { unpack(OLD_ROLES) }
	roles[6] = "cmd:OPENALLBAGS"
	Load(OldSetup({ roles = roles, mouseButtonSet = true, mouseNews = "taken" })) -- as 1.3.0 saved it
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "Y is the mouse button")
	truthy(Printed("It was \"Bags\" before"), "and chat says what it was")
	eq(ns.db.mouseButtonSet, nil, "1.3.0's own note is cleared out of the saved settings")
end)

test("news that 1.3.0 had not said yet is still said", function()
	M.gamepadUI = true
	Load({ introShown = true, mouseButtonSet = true, mouseNews = "given" }) -- 1.3.0 gave Y the job with the Gamepad UI on
	eq(Printed("New:"), false, "not while FreeControl is idle")
	M.gamepadUI = false
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	truthy(Printed("New: Y is now the mouse button.*To give Y another job, click it on the bar%."), "said once FreeControl is in use")
end)

test("a setup from before 1.3 that has the mouse button on another button is left alone", function()
	local roles = { unpack(OLD_ROLES) }
	roles[5] = "cmd:FREECONTROL_TOGGLECURSOR"
	Load(OldSetup({ roles = roles }))
	eq(ns.db.roles[6], "pass", "Y untouched")
	eq(ns.Mouse:GetBarButtonName(), "X", "the player's own choice stands")
	eq(Printed("New:"), false, "nothing to say")
end)

test("a setup from before 1.3 on a client with no stick pointer is told nothing about mouse mode", function()
	SetGamePadCursorControl, IsGamePadCursorControlEnabled = nil, nil
	Load(OldSetup())
	eq(Printed("New:"), false, "there is no mouse mode to announce")
	eq(Binding("PAD4"), nil, "and Y is still the player's own")
end)

test("a player who took the mouse button off the bar is left without one, and status says so", function()
	Load(NoMouseButton())
	eq(ns.db.roles[6], "pass", "untouched")
	eq(Binding("PAD4"), nil, "Y unbound by us")
	eq(ns.Mouse:GetBarButtonName(), nil, "so no button brings the pointer out")
	truthy(Problem("No button brings the mouse pointer out"), "which status points out")
end)

test("the stick clicks become the game's mouse-click buttons, and the player's own are put back", function()
	Load()
	eq(M.cvars.GamePadCursorLeftClick, "PADLSTICK", "left click")
	eq(M.cvars.GamePadCursorRightClick, "PADRSTICK", "right click")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "the client's own left click is back")
	eq(M.cvars.GamePadCursorRightClick, "PADRSHOULDER", "and its right click")
	SlashCmdList.FREECONTROL("on")
	eq(M.cvars.GamePadCursorLeftClick, "PADLSTICK", "ours again")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "and restored at logout")
	eq(M.cvars.GamePadCursorRightClick, "PADRSHOULDER", "both")
end)

test("Y brings the mouse pointer out, the stick clicks click windows and the world, Y puts it away", function()
	Load()
	eq(Binding("PADLSTICK"), nil, "the left stick click is the player's own while the pointer is away")
	eq(M.Tap("PADLSTICK"), "unbound", "so a press goes to their binding, not to us")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "pointer out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "left stick click runs the left mouse button's command")
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "right stick click runs the right mouse button's")
	M.Tap("PADLSTICK") -- the pointer is over a window
	M.Tap("PADRSTICK")
	eq(Clicks(), "LeftButton/down,LeftButton/up,RightButton/down,RightButton/up", "real clicks on a window")
	eq(Commands(), "", "and nothing else ran")
	M.cursorOver = "world"
	M.Tap("PADLSTICK")
	M.Tap("PADRSTICK")
	eq(Commands(), "CAMERAORSELECTORMOVE/down,CAMERAORSELECTORMOVE/up,TURNORACTION/down,TURNORACTION/up", "the mouse commands on the world")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "pointer away")
	eq(Binding("PADLSTICK"), nil, "stick clicks handed back")
	eq(Binding("PADRSTICK"), nil, "both of them")
	M.clicks = {}
	eq(M.Tap("PADLSTICK"), "unbound", "and a press is the player's own again")
	eq(Clicks(), "", "not a click")
end)

test("in a fight the mouse button still brings the pointer out and rebinds the clicks", function()
	Load()
	M.EnterCombat()
	M.Tap("PADDUP")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "pointer out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "left click bound by the secure button")
	M.Advance(0.1)
	M.KeyDown("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "RT still selects its set while the cursor is out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "and the clicks survive a set change")
	M.KeyUp("PADRTRIGGER")
	eq(M.PointerVisible(), true, "a trigger does not send the pointer away")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "pointer away")
	eq(Binding("PADLSTICK"), nil, "clicks handed back")
	M.LeaveCombat()
end)

test("when the game brings the pointer out or puts it away by itself, the clicks follow", function()
	Load()
	M.GameShowsPointer() -- a window opened
	M.Advance(0.02)
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "bound once the pointer is seen to be out")
	M.GameHidesPointer() -- the character jumped
	M.Advance(0.02)
	eq(Binding("PADRSTICK"), nil, "and handed back when it is gone")
	eq(ns.Mouse:GetHistory().asked, 0, "none of which FreeControl asked for")
end)

test("a pointer the game brings out in a fight gets its world clicks when the fight ends", function()
	Load()
	M.EnterCombat()
	M.GameShowsPointer()
	M.Advance(0.02)
	eq(Binding("PADLSTICK"), nil, "bindings cannot be changed from ordinary code in a fight")
	M.Tap("PADLSTICK")
	eq(Clicks(), "LeftButton/down,LeftButton/up", "windows can be clicked all the same: that part is the game's own doing")
	M.LeaveCombat()
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "caught up")
end)

test("if the game puts the pointer away mid-fight, one press of the mouse button still brings it back", function()
	Load()
	M.EnterCombat()
	M.Tap("PAD4")
	M.Advance(0.02)
	M.GameHidesPointer() -- the character jumped
	M.Advance(0.02)
	M.Tap("PADDUP")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "out again on the first press")
	M.Advance(0.02)
	M.LeaveCombat()
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "and the world clicks are right once the fight is over")
	M.Tap("PAD4")
	eq(M.cursorControl, false, "away")
	eq(Binding("PADLSTICK"), nil, "everything handed back")
end)

test("the mouse button on the bar is lit while the pointer is out, whoever brought it out", function()
	Load()
	local lit = ns.Buttons.role[6].fc.lit
	eq(lit:GetAlpha(), 0, "dark while the pointer is away")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(lit:GetAlpha(), 1, "lit")
	M.GameHidesPointer()
	M.Advance(0.02)
	eq(lit:GetAlpha(), 0, "dark again")
	M.GameShowsPointer()
	M.Advance(0.02)
	eq(lit:GetAlpha(), 1, "lit when the game brings it out")
	ns.db.roles[6] = "cmd:JUMP"
	ns.RequestRefresh()
	eq(lit:GetAlpha(), 0, "a button that is no longer the mouse button is not lit")
end)

test("the first time the pointer comes out chat explains the clicks, and only that once", function()
	Load()
	M.Tap("PAD4")
	M.Advance(0.02)
	truthy(Printed("Mouse pointer out%. The right stick moves it; Left stick click is the left click and Right stick click is the right click%. Press Y again to put it away; jumping puts it away too"), "explained")
	local lines = #M.printed
	M.Tap("PAD4")
	M.Advance(0.02)
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(#M.printed, lines, "not again")
	eq(ns.db.mouseHintShown, true, "and that is remembered between sessions")
end)

test("the click buttons can be changed and swapped, and a trigger is refused", function()
	Load()
	SlashCmdList.FREECONTROL("click left padlshoulder")
	eq(M.cvars.GamePadCursorLeftClick, "PADLSHOULDER", "left click on the left bumper")
	eq(M.cvars.GamePadEmulateCtrl, "none", "which therefore stops standing in for Ctrl")
	truthy(Printed("Mouse clicks: LB is the left click and Right stick click is the right click"), "confirmed in words")
	SlashCmdList.FREECONTROL("click right padlshoulder")
	eq(ns.db.clickRight, "PADLSHOULDER", "choosing the other click's button")
	eq(ns.db.clickLeft, "PADRSTICK", "swaps the two")
	SlashCmdList.FREECONTROL("click left padrtrigger")
	eq(ns.db.clickLeft, "PADRSTICK", "a trigger is refused")
	truthy(Printed("RT is a trigger, so it cannot also be a mouse click"), "with the reason")
	SlashCmdList.FREECONTROL("click left game")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "'game' gives that click back to the game")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and switching off puts the Ctrl stand-in back")
end)

test("Y can be the left click instead: it clicks while the pointer is out and is a slot key otherwise", function()
	Load(NoMouseButton({ clickLeft = "PAD4" }))
	eq(M.cvars.GamePadCursorLeftClick, "PAD4", "the game is told")
	SlashCmdList.FREECONTROL("mouse")
	M.Advance(0.02)
	eq(Binding("PAD4"), "cmd:CAMERAORSELECTORMOVE", "Y is the left mouse button while the pointer is out")
	M.KeyDown("PADLTRIGGER")
	eq(Binding("PAD4"), "cmd:CAMERAORSELECTORMOVE", "with a trigger held too")
	M.KeyUp("PADLTRIGGER")
	SlashCmdList.FREECONTROL("mouse")
	M.Advance(0.02)
	eq(Binding("PAD4"), nil, "back to the player's own binding")
	M.KeyDown("PADLTRIGGER")
	eq(Binding("PAD4"), "click:FreeControlKey1_6", "and to its slot with a trigger held")
	M.KeyUp("PADLTRIGGER")
end)

test("click settings that make no sense fall back", function()
	Load({ clickLeft = 7, clickRight = "PADRTRIGGER" })
	eq(ns.db.clickLeft, "PADLSTICK", "nonsense becomes the default")
	eq(ns.db.clickRight, "game", "a trigger is left to the game")
	eq(M.cvars.GamePadCursorRightClick, "PADRSHOULDER", "whose own setting stands")
end)

test("a button made a trigger later stops being a click button, and status says so", function()
	Load()
	SlashCmdList.FREECONTROL("key lt padlstick")
	eq(Binding("PADLSTICK"), "click:FreeControlTrigger1", "the left stick click is the left trigger now")
	eq(M.cvars.GamePadCursorLeftClick, "PADRTRIGGER", "so the left click goes back to the game")
	truthy(Problem("PADLSTICK is a trigger, so it cannot also be the left mouse click"), "and status explains")
	M.Tap("PAD4")
	eq(Binding("PADLSTICK"), "click:FreeControlTrigger1", "still the trigger with the pointer out")
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "while the right click works as before")
end)

test("two clicks saved on one button: the left keeps it", function()
	Load({ clickLeft = "PADRSTICK", clickRight = "PADRSTICK" })
	eq(ns.db.clickLeft, "PADRSTICK", "left click")
	eq(ns.db.clickRight, "game", "the right is left to the game")
end)

test("switching FreeControl off and on goes by where the pointer is at that moment", function()
	Load()
	local lit = ns.Buttons.role[6].fc.lit
	M.Tap("PAD4")
	M.Advance(0.02)
	SlashCmdList.FREECONTROL("off")
	eq(next(M.bindings), nil, "no bindings left while off")
	eq(lit:GetAlpha(), 0, "nothing lit")
	M.GameHidesPointer() -- the game puts the pointer away while FreeControl is off
	M.Advance(0.02)
	SlashCmdList.FREECONTROL("on")
	eq(Binding("PADLSTICK"), nil, "switched on with the pointer away: the stick clicks stay the player's own")
	SlashCmdList.FREECONTROL("off")
	M.GameShowsPointer() -- and brings it out again
	M.Advance(0.02)
	eq(next(M.bindings), nil, "the pointer is the game's own business while FreeControl is off")
	eq(lit:GetAlpha(), 0, "FreeControl does not even watch it then")
	SlashCmdList.FREECONTROL("on")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "switched on with the pointer out: the clicks are bound at once")
	eq(lit:GetAlpha(), 1, "and the button is lit")
end)

test("pointer speed scales the game's three cursor speed settings together, from the player's own values", function()
	M.cvars.GamePadCursorSpeedMax = "2" -- a player who had already made the cursor faster
	Load()
	eq(M.cvars.GamePadCursorSpeedStart, "0.1", "left alone at 100%")
	eq(M.cvars.GamePadCursorSpeedMax, "2", "including the player's own change")
	SlashCmdList.FREECONTROL("pointer 150")
	eq(ns.db.cursorSpeed, 1.5, "saved")
	eq(tonumber(M.cvars.GamePadCursorSpeedStart), 0.15, "start speed")
	eq(tonumber(M.cvars.GamePadCursorSpeedAccel), 3, "acceleration")
	eq(tonumber(M.cvars.GamePadCursorSpeedMax), 3, "top speed, from the player's 2")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Pointer speed: 150%%"), "status shows it")
	SlashCmdList.FREECONTROL("pointer 50")
	eq(tonumber(M.cvars.GamePadCursorSpeedMax), 1, "worked out from the player's own value again, not from ours")
	SlashCmdList.FREECONTROL("pointer 1000")
	eq(ns.db.cursorSpeed, 3, "kept within range")
	SlashCmdList.FREECONTROL("pointer 100")
	eq(M.cvars.GamePadCursorSpeedMax, "2", "100% hands the settings back")
	eq(M.cvars.GamePadCursorSpeedStart, "0.1", "all of them")
	SlashCmdList.FREECONTROL("pointer 200")
	eq(tonumber(M.cvars.GamePadCursorSpeedAccel), 4, "doubled")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorSpeedAccel, "2", "and logging out puts the player's own back")
end)

test("a saved pointer speed that makes no sense goes back to 100%", function()
	Load({ cursorSpeed = "fast" })
	eq(ns.db.cursorSpeed, 1, "reset")
	eq(M.cvars.GamePadCursorSpeedMax, "1", "and nothing is changed")
end)

test("a client without the stick pointer is left alone", function()
	SetGamePadCursorControl, IsGamePadCursorControlEnabled = nil, nil
	Load()
	eq(Binding("PAD4"), nil, "the mouse button is not bound to something that cannot work")
	eq(M.cvars.GamePadCursorCentering, "0", "and nothing about the pointer is changed")
	eq(ns.db.cvarApplied.GamePadCursorCentering, nil, "or even claimed")
	SlashCmdList.FREECONTROL("mouse")
	truthy(Printed("This client has no controller mouse pointer"), "the command says so")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Mouse pointer: this client has no controller mouse pointer"), "and so does status")
	ns.db.roles[6] = "pass"
	ns.RequestRefresh()
	eq(Problem("No button brings"), false, "without complaining that no button brings it out")
	M.Advance(1)
	eq(Binding("PADLSTICK"), nil, "no click bindings")
end)

test("the game's setting that pins the pointer to the middle of the screen is switched off while active", function()
	M.cvars.GamePadCursorCentering = "1" -- left on by something else
	Load()
	eq(M.cvars.GamePadCursorCentering, "0", "off, so the stick can move the pointer")
	eq(Problem("GamePadCursorCentering"), false, "nothing to warn about")
	M.cvars.GamePadCursorCentering = "1" -- and if it is turned back on behind our back
	truthy(Problem("GamePadCursorCentering is on, which pins the mouse pointer"), "status says so")
	M.cvars.GamePadCursorCentering = "0"
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorCentering, "1", "and the player's own value is put back at logout")
end)

test("status and the mouse button's tooltip say which buttons click", function()
	Load()
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Mouse pointer: away%. Mouse button: Y %(PAD4%), bound right now to: CLICK FreeControlMouse:LeftButton%. Pointer speed: 100%%"), "state, button and what the button is bound to")
	truthy(Printed("Left click: PADLSTICK %(setting: PADLSTICK%), bound right now to: nothing"), "left click while away")
	truthy(Printed("The game says: stick steers the pointer: no%. Controller steers the camera: no%. Using the controller: no%. Using the mouse: no"), "what the game itself reports")
	truthy(Printed("Since login: mouse button pressed 0 times, pointer asked for 0 times, came out 0, needed a second request 0, never came 0%. Last: nothing yet"), "and what has happened so far")
	truthy(Printed("The game's own pointer settings: GamePadCursorAutoEnable = 0, GamePadCursorForTargeting = 1, GamePadCursorAutoDisableSticks = 2, GamePadCursorAutoDisableJump = 1, GamePadCursorCentering = 0, GamePadCursorCenteredEmulation = 1"), "with the settings that decide when the game brings it out and hides it")
	M.printed = {}
	M.Tap("PAD4")
	M.Advance(0.02)
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Mouse pointer: out"), "out")
	truthy(Printed("Right click: PADRSTICK %(setting: PADRSTICK%), bound right now to: TURNORACTION"), "right click while out")
	truthy(Printed("The game says: stick steers the pointer: yes%. Controller steers the camera: no%. Using the controller: yes"), "the game's side of it")
	truthy(Printed("mouse button pressed 1 times, pointer asked for 1 times, came out 1, needed a second request 0, never came 0%. Last: came out"), "and the count")
	M.Tap("PAD4")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Last: put away"), "putting it away is the last thing that happened")
	local role = ns.Buttons.role[6]
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[2], "Mouse pointer on / off", "what the button does")
	truthy(GameTooltip.lines[3]:find("Press it to bring the mouse pointer out, and again to put it away%. The right stick moves the pointer; Left stick click is the left click and Right stick click is the right click"), "and which buttons click")
end)

test("status names the mouse button's own binding when FreeControl has none", function()
	Load(NoMouseButton())
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Mouse pointer: away%. Mouse button: none %(%-%), bound right now to: nothing"), "no button")
end)

test("status warns when the mouse button is also a click button", function()
	Load({ clickLeft = "PAD4" })
	truthy(Problem("Y is both the mouse button and a click button"), "warned")
end)

-- True when one of the texts on a settings page matches.
local function PageSays(panel, pattern)
	for _, text in ipairs(panel.__texts) do
		if (text:GetText() or ""):find(pattern) then return true end
	end
	return false
end

test("mouse mode has a page of its own that explains it and names the button that brings the pointer out", function()
	Load()
	eq(M.subcategories[1].GetID(), "Mouse mode", "a page under FreeControl")
	local main = ns.Options.panel
	Open(main)
	truthy(PageSays(main, "^Mouse mode and other buttons$"), "the main page has its heading and its switch")
	truthy(PageSays(main, "^Stance sets$"), "and the stance choice under its name")
	local toMouse
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Clicks and speed..." then toMouse = frame end
	end
	toMouse:GetScript("OnClick")(toMouse)
	eq(M.opened[#M.opened], "Mouse mode", "and a button that leads to the page")
	local panel = ns.Options.mousePanel
	Open(panel)
	truthy(PageSays(panel, "^Left click$") and PageSays(panel, "^Right click$") and PageSays(panel, "^Pointer speed$"), "the two click buttons and the pointer speed")
	truthy(PageSays(panel, "Y brings the mouse pointer out and puts it away; jumping puts it away too%. FreeControl binds it: there is nothing to set up%. While the pointer is out, the right stick moves it and the two buttons below click"), "the explanation")
	ns.db.roles[6] = "pass"
	ns.RequestRefresh()
	truthy(PageSays(panel, "No button brings the mouse pointer out%. Click a no%-trigger button on the bar and choose \"Mouse pointer on / off\", or give a bumper or a paddle that job under Other buttons"), "and it says so when no button does")
end)

test("tooltips name the button and what it does", function()
	Load()
	local empty = M.frames.FreeControlButton1_5
	empty:GetScript("OnEnter")(empty)
	eq(GameTooltip.lines[1], "LT + X", "empty slot is named")
	M.actions[189] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 189)
	eq(GameTooltip.lines[1], "action 189", "refreshes to the action")
	eq(GameTooltip.lines[2], "LT + X", "with the button name under it")
	empty:GetScript("OnLeave")(empty)

	local role = ns.Buttons.role[8]
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[1], "A", "role button is named")
	eq(GameTooltip.lines[2], "Jump", "and says what it does")
end)

test("labels follow the controller: PlayStation shapes and L2 / R2", function()
	M.labelStyle = "Shapes"
	Load()
	truthy(M.frames.FreeControlButton1_5.fc.glyph:GetTexture():find("Glyph%-Square$"), "square on the left face button")
	truthy(ns.Bars.deco[1].labels[1].texture:GetTexture():find("Badge%-L2$"), "L2 badge")
	eq(ns.Layout.GetButtonName(3, 8), "L2 + R2 + Cross", "button name")
end)

test("settings page buttons step through choices when there is no menu system", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	eq(ns.db.labelStyle, "auto", "starts on auto")
	ns.db.roles[6] = "pass"
	ns.Options:OpenRoleMenu(ns.Buttons.role[6], 6)
	eq(ns.db.roles[6], "cmd:INTERACTTARGET", "'pass' steps to the first command")
	eq(Binding("PAD4"), "cmd:INTERACTTARGET", "and it is bound")
end)

test("settings page buttons open a menu when the client has one", function()
	local picked
	MenuUtil = {
		CreateContextMenu = function(owner, generator)
			local root = { items = {} }
			function root:CreateRadio(text, isSelected, onSelect, data)
				self.items[#self.items + 1] = { text = text, isSelected = isSelected, onSelect = onSelect }
			end
			generator(owner, root)
			picked = root
		end,
	}
	Load({ mouseStep = 2, roles = { [6] = "pass" } })
	ns.Options:OpenRoleMenu(ns.Buttons.role[6], 6)
	eq(picked.items[1].text, "Action slot", "first choice")
	eq(picked.items[2].isSelected(), true, "'My own key binding' is the current one")
	picked.items[4].onSelect()
	eq(ns.db.roles[6], "cmd:JUMP", "picking sets the role")
	eq(picked.items[4].isSelected(), true, "and the menu shows it selected")
	eq(picked.items[2].isSelected(), false, "and no longer the old one")
end)

test("a button left to the player's own binding says what that binding is", function()
	M.userBindings = { PAD4 = "TARGETNEARESTENEMY" }
	Load({ mouseStep = 2, roles = { [6] = "pass" } })
	local role = ns.Buttons.role[6]
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[2], "Your own key binding: <TARGETNEARESTENEMY>", "names the binding")
	M.userBindings = nil
	role:GetScript("OnEnter")(role)
	truthy(GameTooltip.lines[2]:find("nothing is bound"), "says when nothing is bound")
end)

test("status reports the stance slots and agrees with the client", function()
	Load({ stanceSet = "rt" })
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("No stance or form bar is up right now"), "outside any stance")
	truthy(Printed("Stances or forms the game lists: Stealth%."), "the forms the game lists for the class")
	M.bonusbar = 3
	M.RunDrivers()
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Stance bar 3 is up%. The bar is following stance bar 3$"), "what the game says and what the secure code went by")
	truthy(Printed("Stance 3: its controller slots start at 281 %(the game says 281%)"), "the controller's stance slots")
	truthy(Printed("Stance 3: its regular action bar slots start at 97 %(the game says 97%)"), "and the regular bar's")
	eq(Printed("these differ"), false, "no mismatch")
	truthy(Printed("Page 1 of 3 %(pages: on, page selector: shown%)%. Class: ROGUE%. Changes with your stance or form %(setting: rt%): RT set, on page 1"), "names what changes, and where")
end)

test("status says which form the character is in, and flags a bar the secure code did not follow", function()
	M.class = "DRUID"
	Load()
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Stances or forms the game lists: Bear Form, Aquatic Form, Cat Form %(in it now%), Travel Form, Moonkin Form%."), "the list, with the one in use")
	truthy(Printed("Stance bar 1 is up%. The bar is following stance bar 1$"), "both agree")
	M.printed = {}
	M.bonusbar = 3 -- the game says another bar is up, but the macro condition was never looked at again
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Stance bar 3 is up%. The bar is following stance bar 1.*these differ, please report it"), "a stance the bar did not follow is flagged")
	M.printed = {}
	M.bonusbar = 6
	M.RunDrivers()
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("FreeControl has slots for stance bars 1 to 5 only, please report this one"), "and so is a stance bar there are no slots for")
	eq(Slots(2), "193 194 195 196 197 198 199 200", "for which the buttons keep their plain slots")
end)

test("a form with no bar of its own is listed, and changes nothing", function()
	M.class = "DRUID"
	Load()
	M.ShapeshiftTo("Travel Form")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Travel Form %(in it now%)"), "status knows the form")
	truthy(Printed("No stance or form bar is up right now"), "and that it brings no bar")
	eq(Slots(1), "185 186 187 188 189 190 191 192", "the buttons stay as they are")
end)

test("status says so when the game keeps a stance's slots somewhere else", function()
	Load()
	M.bonusbar = 2
	C_ActionBar.GetBonusBarIndex = function() return 9 end -- a client that pages differently
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Stance 2: its regular action bar slots start at 85 %(the game says 97%).*these differ, please report it"), "flagged")
	eq(Printed("controller slots start at 273 %(the game says 273%).*these differ"), false, "the line that agrees is not")
end)

test("reset puts the bar back", function()
	Load({ point = { 300, 500 }, scale = 1.5 })
	SlashCmdList.FREECONTROL("reset")
	eq(ns.db.point[1], 0, "x")
	eq(ns.db.point[2], 270, "y")
	eq(ns.db.scale, 1, "scale")
	ns.db.point[1] = 99
	eq(ns.DEFAULTS.point[1], 0, "the defaults table is not shared with the saved one")
end)

test("a command typed by hand still gets a name and an icon", function()
	Load({ roles = { "action", "action", "action", "action", "cmd:TOGGLESHEATH" } })
	eq(Binding("PAD3"), "cmd:TOGGLESHEATH", "bound")
	local role = ns.Buttons.role[5]
	truthy(role.fc.icon:GetTexture():find("Role%-Generic$"), "generic icon")
	role:GetScript("OnEnter")(role)
	eq(GameTooltip.lines[2], "<TOGGLESHEATH>", "named by the game")
end)

test("drag and drop is free when the action bars are unlocked", function()
	M.lockActionBars = false
	Load()
	M.actions[185] = { texture = "icon" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	local button = M.frames.FreeControlButton1_1
	button:GetScript("OnDragStart")(button)
	eq(M.picked[1], 185, "picked up without a modifier")
	-- clicking a slot while holding something drops it there (UseAction places what is on the cursor)
	M.Click(M.frames.FreeControlButton1_2, "LeftButton", false)
	eq(M.placed[1], 186, "dropped by clicking")
	eq(Used(), "", "and nothing was cast")
end)

test("a trigger that stands in for Shift is made a plain button, other buttons are left alone", function()
	Load()
	eq(M.cvars.GamePadEmulateShift, "none", "left trigger: stand-in off")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "left bumper still Ctrl: not one of our buttons")
	eq(Problem("act as a modifier"), false, "nothing to warn about")
	M.KeyDown("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "holding it selects the left set")
	M.KeyUp("PADLTRIGGER")

	-- move the left trigger onto the bumper: the two stand-ins swap
	SlashCmdList.FREECONTROL("key lt PADLSHOULDER")
	eq(M.cvars.GamePadEmulateShift, "PADLTRIGGER", "old trigger gets its stand-in back")
	eq(M.cvars.GamePadEmulateCtrl, "none", "new trigger loses its own")
	M.KeyDown("PADLSHOULDER")
	eq(ns.Bindings:GetActiveSet(), 1, "the bumper now selects the left set")
	M.KeyUp("PADLSHOULDER")

	-- and if something sets it again behind our back, status says so
	M.cvars.GamePadEmulateCtrl = "PADLSHOULDER"
	truthy(Problem("GamePadEmulateCtrl"), "warns")
	eq(M.KeyDown("PADLSHOULDER"), "modifier", "because the press no longer arrives")
end)

test("the first login explains itself once", function()
	Load()
	truthy(Printed("Hold a trigger"), "hint shown")
	truthy(Printed("Y brings out a mouse pointer that the right stick steers; Left stick click is the left click"), "with the mouse button")
	eq(Printed("New:"), false, "and not the note meant for older setups")
	local saved = FreeControlDB
	M.printed = {}
	ns.db.roles[6] = "pass" -- a player who took the mouse button off the bar knows it is there
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	eq(Printed("Hold a trigger"), false, "not repeated")
	eq(Printed("mouse pointer"), false, "none of it")
	eq(Printed("New:"), false, "and no note meant for setups from before 1.3")
	eq(saved.roles[6], "pass", "and the button they took off the bar stays off")
	eq(saved.introShown, true, "remembered")
end)

test("what is new is not announced while the Gamepad UI is on, and is kept for the login after it", function()
	M.gamepadUI = true
	M.class = "DRUID"
	Load(OldSetup())
	eq(Printed("New:"), false, "the Gamepad UI line is all there is")
	eq(Printed("Druid"), false, "nothing about forms either")
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "the button is ready for when FreeControl is used again")
	M.gamepadUI = false
	M.printed = {}
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	truthy(Printed("New: Y is now the mouse button"), "said at the first login with FreeControl in use")
	truthy(Printed("Druid: RT set, LT set and the D%-pad"), "with the Druid note")
	M.printed = {}
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	eq(#M.printed, 0, "and not after that")
end)

test("what is new is not announced while FreeControl is switched off", function()
	M.class = "DRUID"
	Load(OldSetup({ enabled = false }))
	eq(#M.printed, 0, "nothing at all is said")
	eq(ns.db.stanceNoteShown, false, "and the Druid note is kept for when it is switched on")
	eq(ns.db.mouseNews, "pass", "as is the news about the mouse button: what Y was before")
end)

test("a saved note that makes no sense is dropped", function()
	Load({ introShown = true, mouseStep = 2, mouseNews = "everything" })
	eq(ns.db.mouseNews, nil, "dropped")
	eq(Printed("New:"), false, "and nothing is said")
end)

test("a saved step that makes no sense is taken as not done", function()
	Load(OldSetup({ mouseStep = "done" }))
	eq(ns.db.mouseStep, 2, "worked out afresh")
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "and Y is given the job")
end)

test("a command button on the D-pad shows the whole of its icon, ring and all", function()
	local roles = { "cmd:TARGETNEARESTENEMY", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ roles = roles })
	local function Shown(frame)
		local c = frame.fc.icon.calls.SetTexCoord
		return ("%.2f %.2f %.2f %.2f"):format(c[1], c[2], c[3], c[4])
	end
	eq(Shown(ns.Buttons.role[1]), "0.00 1.00 0.00 1.00", "a square command button: nothing trimmed, or its ring would be cut")
	eq(Shown(ns.Buttons.role[5]), "0.00 1.00 0.00 1.00", "a round one never was")
	eq(Shown(M.frames.FreeControlButton0_2), "0.07 0.93 0.07 0.93", "a square action slot still trims the border spell icons come with")
end)

test("a setup that was never logged into gets the mouse button without the note for older setups", function()
	Load({ roles = { unpack(OLD_ROLES) } }) -- saved by 1.1 while the Gamepad UI was on: never introduced
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "Y is the mouse button")
	truthy(Printed("Hold a trigger"), "the first-login lines")
	truthy(Printed("Y brings out a mouse pointer"), "which cover the mouse button")
	eq(Printed("New:"), false, "so the note is not needed")
	M.printed = {}
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	eq(Printed("New:"), false, "at the next login either")
end)

test("the game refusing a call is kept for status, with which call it was", function()
	Load()
	M.Fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "CastSpellByName()")
	eq(#ns.GetProblems(), 0, "another addon's trouble is not ours")
	eq(Printed("refused"), false, "and nothing is said of it")
	M.stack = "[C]: in function 'SetGamePadCursorControl'\n[Interface/AddOns/FreeControl/Mouse.lua]:100: in function <Interface/AddOns/FreeControl/Mouse.lua:96>"
	M.Fire("ADDON_ACTION_BLOCKED", "FreeControl", "SetGamePadCursorControl()")
	M.Fire("ADDON_ACTION_BLOCKED", "FreeControl", "SetGamePadCursorControl()")
	eq(#ns.GetProblems(), 1, "ours is kept")
	eq(ns.GetProblems()[1].count, 2, "and counted")
	truthy(Printed("The game refused something FreeControl asked of it"), "said in chat the first time")
	eq(Printed("Something went wrong inside FreeControl"), false, "in its own words: it is not an error of FreeControl's")
	M.printed = {}
	M.Fire("ADDON_ACTION_FORBIDDEN", "FreeControl", "SetGamePadCursorControl()")
	eq(#ns.GetProblems(), 2, "a call that is never allowed is another matter than one refused for now")
	eq(Printed("The game refused something"), false, "the chat is told once")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("2 time%(s%): The game refused to let FreeControl call SetGamePadCursorControl%(%)"), "and status names the call")
	truthy(Printed("1 time%(s%): The game refused to let FreeControl call SetGamePadCursorControl%(%)"), "both of them")
	truthy(Printed("never allowed to an addon"), "and says which kind the second was")
	eq(#M.luaErrors, 0, "it is not a Lua error, so nothing goes to the error handler")
end)

-- On this client the game names every refused call "UNKNOWN()". What tells one from another is
-- where it was asked from and when, and that is what the status has to say.
test("a refused call the game does not name is told by where it was asked from and when", function()
	Load()
	M.refuseOpen = true
	M.now = M.now + 42
	-- Typed three times, from one line: the way there is part of what makes a refusal the same.
	for _ = 1, 3 do
		SlashCmdList.FREECONTROL("")
	end
	eq(#M.opened, 0, "the window did not open")
	local problems = ns.GetProblems()
	eq(#problems, 1, "the refusal is kept, once: the same call from the same place is the same refusal")
	eq(problems[1].count, 3, "and counted")
	local refusal = problems[1].refusal
	eq(refusal.step, "opening the settings window", "with the step FreeControl had named")
	eq(refusal.fight, false, "that no fight was on")
	eq(refusal.event, nil, "that no event of the game's was being answered: it was typed")
	eq(math.floor(refusal.after), 42, "and how long after login it was")
	truthy(refusal.where:find("Options%.lua:%d+"), "the line of FreeControl that asked: " .. tostring(refusal.where))
	truthy(refusal.where:find("Core%.lua:%d+"), "by way of the step's name")
	eq(refusal.where:find("FreeControl/"), nil, "its own files without their folder")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("3 time%(s%): The game refused to let FreeControl call UNKNOWN%(%)"), "the status says what the game said, and how often")
	truthy(Printed("First time: 42 seconds after login, out of a fight, while opening the settings window%."), "when it was, and what was being done")
	truthy(Printed("Asked from: .*Options%.lua:%d+"), "and where it was asked from")
	SlashCmdList.FREECONTROL("buttons")
	eq(#problems, 2, "the same call asked from another place is another refusal")
end)

test("a refusal in a fight, while one of the game's events is answered, says both", function()
	Load()
	ns.On("PLAYER_TARGET_CHANGED", function()
		M.Refuse()
	end)
	M.EnterCombat()
	M.Fire("PLAYER_TARGET_CHANGED")
	local refusal = ns.GetProblems()[1].refusal
	eq(refusal.fight, true, "a fight was on")
	eq(refusal.event, "PLAYER_TARGET_CHANGED", "and this was the event")
	eq(refusal.step, nil, "no step was named")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("in a fight, answering PLAYER_TARGET_CHANGED%."), "the status says so")
	M.LeaveCombat()
	M.Refuse()
	eq(#ns.GetProblems(), 2, "the same call out of a fight is kept apart")
	eq(ns.GetProblems()[2].refusal.event, nil, "and no event is being answered any more")
end)

test("the way to a refused call is read from the game's account of its stack, in each of its forms", function()
	Load()
	local function Where(stack)
		M.stack = stack
		M.Refuse()
		local problems = ns.GetProblems()
		return problems[#problems].refusal.where
	end
	eq(Where("[C]: ?\n[C]: in function 'SetCVar'\n"
		.. "[Interface/AddOns/Blizzard_SharedXMLBase/CvarUtil.lua]:13: in function <Interface/AddOns/Blizzard_SharedXMLBase/CvarUtil.lua:9>\n"
		.. "[tail call]: ?\n"
		.. "[Interface/AddOns/FreeControl/CVars.lua]:268: in function <Interface/AddOns/FreeControl/CVars.lua:266>\n"
		.. "[Interface/AddOns/FreeControl/Core.lua]:480: in function 'Refresh'"),
		"SetCVar < Blizzard_SharedXMLBase/CvarUtil.lua:13 < CVars.lua:268 < Core.lua:480", "this client's")
	eq(Where("[string \"=[C]\"]: in function `Show'\n[string \"@Interface/AddOns/FreeControl/Bars.lua\"]:295: in function `Apply'\n[string \"=(tail call)\"]: ?"),
		"Show < Bars.lua:295", "an older client's")
	eq(Where("[C]: in function 'SetScale'\nInterface\\AddOns\\FreeControl\\Bars.lua:273: in function 'OnSetChanged'"),
		"SetScale < Bars.lua:273", "with the folders written the other way")
	eq(Where("[C]: ?\n[C]: ?"), nil, "nothing where the game names nothing")
	eq(Where("[C]: ?\n[C]: ?"), nil, "nor the second time the same account comes")
	local problems = ns.GetProblems()
	eq(problems[#problems].count, 2, "which is the same refusal, counted")
	-- An account seen before reads as it did: it is the same refusal, and no new one.
	local before = #problems
	Where("[C]: in function 'SetScale'\nInterface\\AddOns\\FreeControl\\Bars.lua:273: in function 'OnSetChanged'")
	eq(#problems, before, "no new refusal for a way seen before")
	for _, problem in ipairs(problems) do
		if problem.refusal.where == "SetScale < Bars.lua:273" then
			eq(problem.count, 2, "the one it was is counted once more")
		end
	end
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("The game gave no trace of where it was asked from%."), "and the status says that too")
	local long = {}
	for line = 1, 40 do
		long[line] = ("[Interface/AddOns/FreeControl/Core.lua]:%d: in function <x>"):format(line)
	end
	local _, steps = Where(table.concat(long, "\n")):gsub(" < ", "")
	eq(steps, 9, "a long way there is cut to its first ten lines")
end)

test("when a refusal came is told in seconds, in minutes, or as before the login", function()
	Load(nil, true)
	M.Refuse()
	M.Fire("PLAYER_LOGIN")
	M.Fire("PLAYER_ENTERING_WORLD")
	M.now = M.now + 20
	M.stack = "[C]: in function 'A'"
	M.Refuse()
	M.now = M.now + 580
	M.stack = "[C]: in function 'B'"
	M.Refuse()
	M.stack = nil
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("First time: while the game was still loading, out of a fight"), "before the login")
	truthy(Printed("First time: 20 seconds after login, out of a fight"), "soon after it")
	truthy(Printed("First time: 10 minutes after login, out of a fight"), "and long after")
end)

test("a client without an account of its stack still has its refusals kept", function()
	debugstack = nil
	Load()
	M.Refuse()
	eq(#ns.GetProblems(), 1, "kept")
	eq(ns.GetProblems()[1].refusal.where, nil, "without the way there")
end)

test("a step that ends in an error does not lend its name to a later refusal", function()
	Load()
	M.expectErrors = true
	eq(ns.Try(ns.Doing, "a step that fails", error, "it failed"), false, "the step fails")
	eq(ns.Doing("an outer step", function()
		return ns.Doing("an inner step", function() return "done" end)
	end), "done", "a step inside a step gives back what it returns")
	M.Advance(0.02)
	M.Refuse()
	local problems = ns.GetProblems()
	eq(problems[#problems].refusal.step, nil, "the refusal a frame later has no step")
end)

test("a recording carries the refusals with where they came from", function()
	Load()
	ns.Trace:Start()
	M.refuseOpen = true
	SlashCmdList.FREECONTROL("")
	local text = ns.Trace:GetText()
	truthy(text:find("REFUSED The game refused to let FreeControl call UNKNOWN%(%)%. First time: [^\n]* Asked from: [^\n]*Options%.lua:%d+"), "as it happens, on one line")
	truthy(text:find("ERROR since login, 1 time%(s%): The game refused[^\n]*\n   First time: [^\n]*\n   Asked from: [^\n]*Options%.lua:%d+"),
		"and in the list at the end, with when it was and the way there")
end)

---------------------------------------------------------------------------
-- The glow of a proc
---------------------------------------------------------------------------
local function Glowing(button)
	local fc = button.fc
	eq(fc.procPulse:IsPlaying(), fc.proc:GetAlpha() == 1, "the glow pulses exactly while it shows")
	return fc.proc:GetAlpha() == 1
end

-- Puts something in a slot the way the game reports it.
local function Fill(slot, action)
	M.actions[slot] = action
	M.Fire("ACTIONBAR_SLOT_CHANGED", slot)
end

test("a button glows while the game says its spell has procced, in a fight too", function()
	Load()
	Fill(185, { texture = "icon", spell = 5001 })
	Fill(186, { texture = "icon", spell = 5002 })
	local button, other = M.frames.FreeControlButton1_1, M.frames.FreeControlButton1_2
	eq(Glowing(button), false, "dark to begin with")
	truthy(button.fc.proc:GetTexture():find("Square%-Proc$"), "the glow of a square button")
	truthy(M.frames.FreeControlButton1_5.fc.proc:GetTexture():find("Round%-Proc$"), "and of a round one")
	M.EnterCombat()
	M.Proc(5001, true)
	eq(Glowing(button), true, "glows when the game says so")
	eq(Glowing(other), false, "and only the button with that spell")
	M.Proc(5002, true)
	eq(Glowing(other), true, "a second proc glows as well")
	M.Proc(5001, false)
	eq(Glowing(button), false, "and stops when the game says it is over")
	eq(Glowing(other), true, "leaving the other alone")
	M.LeaveCombat()
end)

test("a procced spell dropped on a slot glows at once, and taking it away ends the glow", function()
	Load()
	M.overlayed[5001] = true
	local button = M.frames.FreeControlButton1_1
	Fill(185, { texture = "icon", spell = 5001 })
	eq(Glowing(button), true, "glows as soon as it is there")
	Fill(185, { texture = "icon", spell = 5002 })
	eq(Glowing(button), false, "another spell in the slot does not")
	Fill(185, { texture = "icon", spell = 5001 })
	eq(Glowing(button), true, "back again")
	Fill(185, nil)
	eq(Glowing(button), false, "an empty slot is dark")
end)

test("a macro that casts the spell glows, and an item never does", function()
	Load()
	Fill(185, { texture = "icon", macro = 4, macroSpell = 5001 })
	Fill(186, { texture = "icon", item = 5001 })
	Fill(187, { texture = "icon", macro = 5001 })
	M.Proc(5001, true)
	eq(Glowing(M.frames.FreeControlButton1_1), true, "the macro's spell")
	eq(Glowing(M.frames.FreeControlButton1_2), false, "an item that happens to have the spell's number")
	eq(Glowing(M.frames.FreeControlButton1_3), false, "nor a macro that happens to")
end)

test("the glow can be switched off, and status says what is glowing", function()
	Load()
	Fill(185, { texture = "icon", spell = 5001 })
	M.Proc(5001, true)
	local button = M.frames.FreeControlButton1_1
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Proc glow: yes %(the game's proc signal is there: yes%)%. Glowing right now: LT %+ D%-pad Left"), "status names the button")
	SlashCmdList.FREECONTROL("glow off")
	eq(ns.db.procGlow, false, "saved")
	eq(Glowing(button), false, "dark")
	M.Proc(5001, false)
	M.Proc(5001, true)
	eq(Glowing(button), false, "and it stays dark")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Proc glow: no .*Glowing right now: nothing"), "status says so")
	SlashCmdList.FREECONTROL("glow on")
	eq(Glowing(button), true, "switched on again, it picks up the proc that is still running")
end)

test("on a client that seals what is in a slot, nothing glows in a fight and nothing fails", function()
	M.sealActionInfo = true
	Load()
	Fill(185, { texture = "icon", spell = 5001 })
	local button = M.frames.FreeControlButton1_1
	M.EnterCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	M.Proc(5001, true)
	eq(Glowing(button), false, "the spell cannot be read, so it is not asked about")
	M.LeaveCombat()
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	eq(Glowing(button), true, "once it can be read the glow is there")
end)

test("a client without the proc signal gets no glow from it, and no errors", function()
	C_SpellActivationOverlay = nil
	Load()
	Fill(185, { texture = "icon", spell = 5001 })
	M.Fire("SPELL_ACTIVATION_OVERLAY_GLOW_SHOW", 5001)
	eq(Glowing(M.frames.FreeControlButton1_1), false, "nothing to ask")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("the game's proc signal is there: no"), "and status says why")
end)

-- An ability that cannot be used until something has happened.
local function Reactive(slot, name, spell)
	M.spellNames[spell] = name
	Fill(slot, { texture = "icon", spell = spell, usable = false })
end

local function ComeFree(slot)
	M.actions[slot].usable, M.actions[slot].noMana = true, nil
	M.Fire("ACTIONBAR_UPDATE_USABLE")
end

local function TakenBack(slot)
	M.actions[slot].usable, M.actions[slot].noMana = false, nil
	M.Fire("ACTIONBAR_UPDATE_USABLE")
end

test("an ability that comes free for a moment glows until the game takes it back", function()
	Load()
	Reactive(185, "Overpower", 7384)
	Reactive(186, "Eviscerate", 2098) -- unusable without combo points, but not one of these
	local button, finisher = M.frames.FreeControlButton1_1, M.frames.FreeControlButton1_2
	eq(Glowing(button), false, "dark while it cannot be used")
	M.EnterCombat()
	ComeFree(185)
	eq(Glowing(button), true, "glows when the target dodges and it comes free")
	ComeFree(186)
	eq(Glowing(finisher), false, "an ordinary ability becoming usable does not")
	TakenBack(185)
	eq(Glowing(button), false, "and stops when the moment has passed")
	ComeFree(185)
	eq(Glowing(button), true, "the next time, again")
	M.LeaveCombat()
end)

test("an ability that was usable when first seen does not glow: nothing has just happened", function()
	Load()
	M.spellNames[7384] = "Overpower"
	Fill(185, { texture = "icon", spell = 7384 })
	local button = M.frames.FreeControlButton1_1
	eq(Glowing(button), false, "no glow at login")
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "nor at the next look")
end)

test("an ability that comes free while there is no rage for it glows once there is", function()
	Load()
	Reactive(185, "Overpower", 7384)
	local button = M.frames.FreeControlButton1_1
	M.actions[185].noMana = true -- free, but not enough rage: the game reports that instead
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "not while it still cannot be pressed")
	ComeFree(185)
	eq(Glowing(button), true, "as soon as it can")
	M.Advance(15)
	M.actions[185].usable, M.actions[185].noMana = false, true
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "dark again when the rage is spent")
	ComeFree(185)
	eq(Glowing(button), true, "and back while the moment lasts")
	M.Advance(5.5)
	eq(Glowing(button), false, "which is counted from when it came free, not from when the rage came back")
end)

test("the glow of an ability that came free ends by itself after twenty seconds", function()
	Load()
	Reactive(185, "Victory Rush", 34428)
	local button = M.frames.FreeControlButton1_1
	ComeFree(185)
	eq(Glowing(button), true, "glowing")
	M.Advance(19)
	eq(Glowing(button), true, "still, a second before")
	M.Advance(1.1)
	eq(Glowing(button), false, "and over, though the game never said so")
	M.Fire("ACTIONBAR_UPDATE_USABLE")
	eq(Glowing(button), false, "and it stays over while the ability stays usable")
	TakenBack(185)
	ComeFree(185)
	eq(Glowing(button), true, "until it comes free afresh")
end)

test("a redraw in the middle of the moment does not end the glow, another spell in the slot does", function()
	Load()
	Reactive(185, "Riposte", 14251)
	local button = M.frames.FreeControlButton1_1
	ComeFree(185)
	M.Fire("SPELL_UPDATE_ICON")
	M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
	eq(Glowing(button), true, "still glowing after everything was redrawn")
	Fill(185, { texture = "icon", spell = 5002 })
	eq(Glowing(button), false, "a different spell starts from nothing")
	M.spellNames[14251] = "Riposte"
	Fill(185, { texture = "icon", spell = 14251 })
	eq(Glowing(button), false, "and so does the same one, put back while usable")
end)

test("an ability that is always usable from stealth glows only when it comes free outside it", function()
	Load()
	Reactive(185, "Ambush", 8676)
	local button = M.frames.FreeControlButton1_1
	M.stealthed = true
	ComeFree(185)
	eq(Glowing(button), false, "usable because of stealth: nothing to point out")
	M.stealthed = false
	TakenBack(185)
	ComeFree(185)
	eq(Glowing(button), true, "usable in the open: that is the proc")
end)

test("abilities that come free do not glow with the glow switched off", function()
	Load({ procGlow = false })
	Reactive(185, "Overpower", 7384)
	ComeFree(185)
	eq(Glowing(M.frames.FreeControlButton1_1), false, "dark")
end)

---------------------------------------------------------------------------
-- Spell ranks
---------------------------------------------------------------------------
local function SpellIn(slot)
	return M.actions[slot] and M.actions[slot].spell
end

-- A character that knows Fireball rank 1 and Frost Nova, with both on the left set.
local function Mage(saved)
	M.book = { { spell = 101, name = "Fireball" }, { spell = 201, name = "Frost Nova" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	M.actions[186] = { texture = "icon", spell = 201 }
	Load(saved)
	M.Advance(0.02) -- the first look at the slots
end

test("a spell on the bar moves up when a new rank of it is learned", function()
	Mage()
	eq(#M.printed, 2, "nothing to say about ranks at login: only the first-login lines")
	M.Learn(102, "Fireball")
	eq(SpellIn(185), 101, "not on the spot: on the next frame")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "the slot holds the new rank")
	eq(SpellIn(186), 201, "another spell is not touched")
	eq(M.cursor, nil, "and the old rank is not left on the cursor")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball%."), "chat says so")
	eq(Printed("The game does not keep"), false, "without the explanation meant for the first time")
	eq(ns.Buttons:GetSlot(1, 1), 185, "the button still shows its slot")
	eq(M.frames.FreeControlButton1_1.fc.spell, 102, "and has drawn what is in it now")
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 103, "and again for the rank after that")
end)

test("a slot whose spell the game changed without announcing the slot is redrawn when the spell book changes", function()
	Mage()
	local button = M.frames.FreeControlButton1_1
	eq(button.fc.spell, 101, "drawn as rank 1")
	M.actions[185] = { texture = "icon two", spell = 102 } -- the game moved it up itself, and said nothing about the slot
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" }, { spell = 201, name = "Frost Nova" } }
	M.Fire("SPELLS_CHANGED")
	eq(button.fc.spell, 102, "the button knows what it holds now")
	eq(button.fc.icon:GetTexture(), "icon two", "and shows it")
	M.actions[185] = { texture = "icon three", spell = 103 }
	M.Fire("LEARNED_SPELL_IN_SKILL_LINE", 103, 1, false)
	eq(button.fc.icon:GetTexture(), "icon three", "the other event for a learned spell does the same")
end)

test("a spell that the book files under another number while something overrides it still counts as moved", function()
	Mage()
	local real = C_SpellBook.GetSpellBookItemInfo
	C_SpellBook.GetSpellBookItemInfo = function(index, bank) -- the book's rank 2 is shown as an overriding spell
		local item = real(index, bank)
		if item and item.actionID == 102 then item.spellID = 9102 end
		return item
	end
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "the slot holds what the book handed over")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball"), "and that counts as moved")
	eq(Printed("Could not be moved up"), false, "not as refused")
	eq(ns.db.ranks[M.guid][185], 102, "remembered under the number the slot gives")
end)

test("before the game can say whose slots these are, nothing is decided", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	M.guid = nil
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "nothing moved")
	eq(next(ns.db.ranks), nil, "and nothing recorded")
	M.guid = "Player-1-00000001"
	M.Fire("SPELLS_CHANGED")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up once the character is known")
end)

test("a lower rank the player put on a slot is left alone", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	Fill(187, { texture = "icon", spell = 101 }) -- rank 1 on purpose, next to rank 2
	M.Advance(0.02)
	eq(SpellIn(187), 101, "left as it was dropped")
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 103, "the slot that was on the newest rank moves up")
	eq(SpellIn(187), 101, "the one chosen on purpose still does not")
	Fill(187, { texture = "icon", spell = 103 })
	M.Advance(0.02)
	M.Learn(104, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(187), 104, "once the player puts the newest rank there, it is looked after like the rest")
end)

test("the first time a character is seen, every lower rank on the bar is moved up, and chat says why", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" }, { spell = 201, name = "Frost Nova" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	M.actions[190] = { texture = "icon", spell = 101 }
	M.actions[186] = { texture = "icon", spell = 201 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up")
	eq(SpellIn(190), 102, "both of them")
	eq(SpellIn(186), 201, "a spell with one rank is left")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball%."), "named once, though it was in two slots")
	truthy(Printed("The game does not keep the controller's slots on the newest rank outside Gamepad UI mode"), "with the reason, this once")
	M.printed = {}
	Fill(187, { texture = "icon", spell = 101 })
	M.Advance(0.02)
	eq(SpellIn(187), 101, "from then on a lower rank is the player's choice")
	eq(#M.printed, 0, "and nothing is said")
end)

test("what one character's slots held says nothing about another character's", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	Load({ ranks = { ["Player-1-0000BEEF"] = { [185] = 55 } } })
	M.Advance(0.02)
	eq(SpellIn(185), 102, "a character seen for the first time gets its lower ranks moved up")
	eq(ns.db.ranks["Player-1-0000BEEF"][185], 55, "and the other character's record is untouched")
	eq(ns.db.ranks[M.guid][185], 102, "next to its own")
end)

test("in a fight a new rank waits for the fight to end", function()
	Mage()
	M.EnterCombat()
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "slots cannot be filled in combat")
	M.LeaveCombat()
	eq(SpellIn(185), 102, "moved up when it is over")
end)

test("while the player is carrying something, a new rank waits for the cursor to be empty", function()
	Mage()
	M.SetCursor("action")
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "not while something is on the cursor")
	eq(M.cursor, "action", "which is still there")
	M.SetCursor(nil)
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up once it is put down")
end)

test("a slot the game will not fill is reported once and not tried over and over", function()
	Mage()
	M.refusePlace = true
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "the game did not take it")
	eq(M.cursor, nil, "and nothing is left on the cursor")
	truthy(Printed("Could not be moved up to the newest rank: Fireball%. Drag it onto the slot from the spell book%."), "said, with what to do")
	local lines, drops = #M.printed, #M.placed
	M.Fire("SPELLS_CHANGED")
	M.Advance(0.02)
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	M.Advance(0.02)
	eq(#M.printed, lines, "not said again")
	eq(#M.placed, drops, "and not tried again")
	M.refusePlace = false
	M.printed = {}
	SlashCmdList.FREECONTROL("ranks")
	eq(SpellIn(185), 102, "asking for it by hand tries afresh")
	truthy(Printed("Moved up to the newest rank on your bar: Fireball"), "and says so")
end)

test("if the spell book will not hand the spell over, nothing is dropped on the slot", function()
	Mage()
	M.refusePickup = true
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "unchanged")
	eq(#M.placed, 0, "and nothing was dropped with an empty hand")
	truthy(Printed("Could not be moved up to the newest rank: Fireball"), "said")
end)

test("a slot that held something else in between starts afresh", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02) -- slot 185 is on rank 2, and known to be
	Fill(185, { texture = "icon", item = 900 })
	M.Advance(0.02)
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	Fill(185, { texture = "icon", spell = 102 }) -- rank 2 again, now on purpose
	M.Advance(0.02)
	eq(SpellIn(185), 102, "what it held before the item no longer counts")
end)

test("a slot that held a chosen lower rank in between starts afresh too", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02) -- slot 185 is on rank 2, and known to be
	Fill(185, { texture = "icon", spell = 101 }) -- rank 1 on purpose
	M.Advance(0.02)
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	Fill(185, { texture = "icon", spell = 102 }) -- rank 2, now a lower rank, on purpose
	M.Advance(0.02)
	eq(SpellIn(185), 102, "that it once held rank 2 as the newest no longer counts")
end)

test("every page and the stance bars are looked after; the regular action bars are the game's own", function()
	M.book = { { spell = 101, name = "Fireball" } }
	for _, slot in ipairs({ 5, 185, 213, 241, 265, 304 }) do M.actions[slot] = { texture = "icon", spell = 101 } end
	Load()
	M.Advance(0.02)
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "the page that is showing")
	eq(SpellIn(213), 102, "page 2")
	eq(SpellIn(241), 102, "page 3")
	eq(SpellIn(265), 102, "the first stance bar")
	eq(SpellIn(304), 102, "the last slot of the last stance bar")
	eq(SpellIn(5), 101, "a regular action bar slot is not FreeControl's to change")
end)

test("only spells are looked at: items, macros and empty slots are left as they are", function()
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", item = 101 }
	M.actions[186] = { texture = "icon", macro = 101 }
	M.actions[187] = { texture = "icon", macro = 4, macroSpell = 101 }
	Load()
	M.Advance(0.02)
	eq(M.actions[185].item, 101, "an item with the number of a lower rank")
	eq(M.actions[186].macro, 101, "a macro with that number")
	eq(M.actions[187].macroSpell, 101, "a macro that casts the lower rank: a macro names its spell itself")
	eq(#M.placed, 0, "nothing was dropped anywhere")
	eq(Printed("Moved up"), false, "and nothing is said")
end)

test("two different spells of one name: a lower rank is not moved to either", function()
	M.book = { { spell = 101, name = "Blessing", low = true }, { spell = 102, name = "Blessing" }, { spell = 150, name = "Blessing" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "there is no telling which of the two it belongs to")
	eq(#M.placed, 0, "so nothing is tried")
end)

test("passive spells, another specialisation's spells and spells not yet learned are not ranks to move to", function()
	M.book = {
		{ spell = 101, name = "Fireball", low = true },
		{ spell = 102, name = "Fireball", passive = true },
		{ spell = 103, name = "Fireball", offSpec = true },
		{ spell = 104, name = "Fireball", passive = "future" },
	}
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "none of them replaces it")
	eq(#M.placed, 0, "nothing was tried")
end)

test("before the spell book is loaded nothing is decided; once it is, the lower ranks move up", function()
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(ns.db.ranks[M.guid], nil, "an empty spell book is not a first look at the character")
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.Fire("SPELLS_CHANGED")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "moved up when the book arrives")
end)

test("looking after ranks can be switched off, and asked for by hand", function()
	Mage()
	SlashCmdList.FREECONTROL("ranks off")
	eq(ns.db.keepRanks, false, "saved")
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "left alone")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Spell ranks: kept at the newest rank: no%. On a lower rank right now: Fireball%."), "status lists what is behind")
	M.EnterCombat()
	SlashCmdList.FREECONTROL("ranks")
	truthy(Printed("In combat; type it again when the fight is over"), "not in a fight")
	M.LeaveCombat()
	M.SetCursor("action")
	SlashCmdList.FREECONTROL("ranks")
	truthy(Printed("Put down what is on the cursor first"), "nor with something on the cursor")
	M.SetCursor(nil)
	eq(SpellIn(185), 101, "nothing moved by either")
	SlashCmdList.FREECONTROL("ranks")
	eq(SpellIn(185), 102, "by hand it moves up")
	M.printed = {}
	SlashCmdList.FREECONTROL("ranks")
	truthy(Printed("Every spell on the controller's slots is at its newest rank"), "and a second time there is nothing to do")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("On a lower rank right now: none"), "as status agrees")
	SlashCmdList.FREECONTROL("ranks on")
	eq(ns.db.keepRanks, true, "switched on again")
	M.Learn(103, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 103, "it follows the next rank by itself")
end)

test("asking for every rank by hand also moves a lower rank the player had chosen", function()
	Mage()
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	Fill(187, { texture = "icon", spell = 101 })
	M.Advance(0.02)
	SlashCmdList.FREECONTROL("ranks")
	eq(SpellIn(187), 102, "that is what was asked for")
end)

test("with FreeControl switched off no slot is touched", function()
	Mage()
	SlashCmdList.FREECONTROL("off")
	M.Learn(102, "Fireball")
	M.Advance(0.02)
	eq(SpellIn(185), 101, "off: left alone")
	M.printed = {}
	SlashCmdList.FREECONTROL("ranks")
	truthy(Printed("FreeControl is switched off or idle"), "and the command says why")
	eq(SpellIn(185), 101, "without doing anything")
	SlashCmdList.FREECONTROL("on")
	M.Advance(0.02)
	eq(SpellIn(185), 102, "switched on again, it catches up")
end)

test("a client whose spell book does not tell lower ranks apart is left alone, and status says so", function()
	C_SpellBook.IsSpellBookItemLowRank = nil
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[185] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(185), 101, "nothing is moved")
	SlashCmdList.FREECONTROL("ranks")
	truthy(Printed("This client's spell book does not say which spells are lower ranks"), "the command says why")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Spell ranks: this client's spell book does not say which spells are lower ranks"), "and so does status")
end)

test("with the regular action bars as the slots there is nothing of the controller's to look after", function()
	C_GamepadUI = nil
	M.book = { { spell = 101, name = "Fireball", low = true }, { spell = 102, name = "Fireball" } }
	M.actions[61] = { texture = "icon", spell = 101 }
	Load()
	M.Advance(0.02)
	eq(SpellIn(61), 101, "the game looks after those itself")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Spell ranks: no controller slots to look after"), "status says so")
end)

test("a saved record of ranks that makes no sense is dropped", function()
	Load({ ranks = { broken = 5, ["Player-1-0000BEEF"] = { [185] = 101 } } })
	eq(ns.db.ranks.broken, nil, "dropped")
	eq(ns.db.ranks["Player-1-0000BEEF"][185], 101, "a real one is kept")
end)

test("the settings page has the two spell options", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local found = {}
	for _, frame in ipairs(M.all) do
		if frame.Text and frame.Text:GetText() then found[frame.Text:GetText()] = frame end
	end
	truthy(found["Glow when a spell procs"], "the glow")
	truthy(found["Keep spells at their newest rank"], "and the ranks")
	eq(found["Glow when a spell procs"]:GetChecked(), true, "both ticked to begin with")
	found["Keep spells at their newest rank"]:SetChecked(false)
	found["Keep spells at their newest rank"]:GetScript("OnClick")(found["Keep spells at their newest rank"])
	eq(ns.db.keepRanks, false, "unticking saves it")
end)


---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------
-- What each page shows with nothing changed: the layout of Blizzard's controller bars.
local PAGE = {
	{ [0] = "181 182 183 184 - - - -", "185 186 187 188 189 190 191 192", "193 194 195 196 197 198 199 200", "201 202 203 204 205 206 207 208" },
	{ [0] = "209 210 211 212 - - - -", "213 214 215 216 217 218 219 220", "221 222 223 224 225 226 227 228", "229 230 231 232 233 234 235 236" },
	{ [0] = "237 238 239 240 - - - -", "241 242 243 244 245 246 247 248", "249 250 251 252 253 254 255 256", "257 258 259 260 261 262 263 264" },
}

local function ShowsPage(page, what)
	for set = 0, 3 do eq(Slots(set), PAGE[page][set], ("%s: page %d, set %d"):format(what, page, set)) end
end

-- The slot each key button would cast, which has to be the slot its picture shows.
local function KeySlots(set)
	local out = {}
	for index = 1, 8 do
		local key = M.frames[("FreeControlKey%d_%d"):format(set, index)]
		out[index] = key:IsShown() and tostring(key:GetAttribute("action")) or "-"
	end
	return table.concat(out, " ")
end

local function PageNumber()
	return tonumber(ns.Bars.pager.number:GetText())
end

test("the arrows in the middle of the bar turn the page, round and round", function()
	Load()
	local next, prev = M.frames.FreeControlPageNext, M.frames.FreeControlPagePrev
	truthy(next:IsVisible() and prev:IsVisible(), "both arrows are on the bar")
	truthy(ns.Bars.pager:IsVisible(), "and the number between them")
	eq(PageNumber(), 1, "which is the page being shown")
	ShowsPage(1, "to begin with")
	M.MouseClick(next)
	ShowsPage(2, "one click on")
	eq(ns.Bars.pager.number:GetText(), "2", "the number follows, as text for the font string")
	eq(ns.db.page, 2, "and the page is remembered")
	for set = 0, 3 do eq(KeySlots(set), PAGE[2][set], "the keys cast what the pictures show, set " .. set) end
	M.MouseClick(next)
	ShowsPage(3, "two clicks on")
	M.MouseClick(next)
	ShowsPage(1, "after the last page comes the first")
	M.MouseClick(prev)
	ShowsPage(3, "and before the first the last")
	M.MouseClick(prev)
	ShowsPage(2, "back one more")
	eq(ns.db.page, 2, "remembered again")
	eq(#M.luaErrors, 0, "nothing went wrong on the way")
end)

test("a click turns one page, on the way down", function()
	Load()
	local next = M.frames.FreeControlPageNext
	M.Click(next, "LeftButton", true)
	eq(ns.db.page, 2, "at once, on the press")
	M.Click(next, "LeftButton", false)
	eq(ns.db.page, 2, "the release does nothing more")
end)

test("a button bound to a page arrow turns the page in the middle of a fight", function()
	M.userBindings = { PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton", PADLSHOULDER = "CLICK FreeControlPagePrev:LeftButton" }
	Load()
	M.actions[214] = { texture = "page two" }
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "in combat")
	eq(PageNumber(), 2, "the number too")
	eq(M.frames.FreeControlButton1_2.fc.icon:GetTexture(), "page two", "the buttons draw the new page's actions at once")
	M.KeyDown("PADLTRIGGER")
	M.Tap("PADDUP")
	M.KeyUp("PADLTRIGGER")
	eq(Used(), "214", "and a key casts from the page being shown")
	M.Tap("PADLSHOULDER")
	M.Tap("PADLSHOULDER")
	ShowsPage(3, "back past the first page to the last")
	eq(ns.db.page, 3, "remembered, though it was a fight")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "no protected call was refused")
end)

test("the page shown at logout is the page shown at the next login", function()
	Load({ page = 3 })
	ShowsPage(3, "saved page")
	eq(PageNumber(), 3, "the number")
	eq(M.frames.FreeControlHeader:GetAttribute("fc-page"), 3, "the secure header starts from it")
end)

test("the settings page and /fc page turn the page as well, and follow the arrows", function()
	Load()
	Open(ns.Options.panel)
	local button
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Page 1" then button = frame end
	end
	truthy(button, "the page choice on the settings page")
	SlashCmdList.FREECONTROL("page 3")
	ShowsPage(3, "/fc page 3")
	eq(button:GetText(), "Page 3", "the settings page shows it")
	M.MouseClick(M.frames.FreeControlPageNext)
	eq(button:GetText(), "Page 1", "and follows the arrows while it is open")
	button:GetScript("OnClick")(button)
	ShowsPage(2, "its own button steps on")
	SlashCmdList.FREECONTROL("page 4")
	eq(ns.db.page, 2, "there is no page 4")
end)

test("turned in a fight from the settings, the page waits; the arrows do not have to", function()
	Load()
	M.EnterCombat()
	M.printed = {}
	SlashCmdList.FREECONTROL("page 2")
	truthy(Printed("In combat"), "ordinary code may not touch the buttons in a fight, and says so")
	ShowsPage(1, "still page 1")
	M.MouseClick(M.frames.FreeControlPageNext)
	M.MouseClick(M.frames.FreeControlPageNext)
	ShowsPage(3, "the arrows are secure code")
	M.LeaveCombat()
	ShowsPage(3, "and what they chose stands when the fight ends: the page asked for earlier is not forced on top")
end)

test("with the regular action bars as the slots there is one page, and no arrows", function()
	Load({ slotSource = "bars", page = 2 })
	eq(ns.Layout.GetPageCount(), 1, "one page")
	eq(M.frames.FreeControlPageNext:IsShown(), false, "no arrow up")
	eq(M.frames.FreeControlPagePrev:IsShown(), false, "no arrow down")
	eq(ns.Bars.pager:IsShown(), false, "no number")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "the bars' own slots")
	M.userBindings = { PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton" }
	M.Tap("PADRSHOULDER")
	eq(Slots(1), "61 62 63 64 65 66 67 68", "a button bound to an arrow does nothing")
	eq(ns.db.page, 2, "and the page saved for the controller's slots is kept")
	SlashCmdList.FREECONTROL("slots gamepad")
	ShowsPage(2, "it is back when they are")
	truthy(M.frames.FreeControlPageNext:IsShown(), "with the arrows")
end)

test("switched off, a button bound to a page arrow does nothing", function()
	M.userBindings = { PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton" }
	Load()
	SlashCmdList.FREECONTROL("off")
	M.Tap("PADRSHOULDER")
	eq(ns.db.page, 1, "the page is not turned behind the player's back")
	SlashCmdList.FREECONTROL("on")
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "on again, it works again")
end)

test("all 96 slots are independent across pages, including the four no-trigger face buttons", function()
	Load({ roles = { "action", "action", "action", "action", "action", "action", "action", "action" }, mouseStep = 2 })
	local seen = {}
	for page = 1, 3 do
		for set = 0, 3 do
			for index = 1, 8 do
				local slot = ns.Buttons:GetSlot(set, index)
				truthy(slot, "all buttons have a slot")
				eq(seen[slot], nil, "page " .. page .. " has exclusive use of " .. slot)
				seen[slot] = true
				local proxy = ns.Buttons.proxy[set][index]
				eq(proxy:GetAttribute("fc-face") or proxy:GetAttribute("action"), slot, "secure key matches the display")
			end
		end
		M.MouseClick(M.frames.FreeControlPageNext)
	end
	for slot = 181, 264 do truthy(seen[slot], "all 84 native slots are still present") end
	for slot = 265, 304 do eq(seen[slot], nil, "no stance slot used") end
end)

test("turning the page keeps the range checks in step: one for each slot on show, none left behind", function()
	Load()
	local function Check(what)
		local shown = {}
		for set = 0, 3 do
			for index = 1, 8 do
				local slot = ns.Buttons:GetSlot(set, index)
				if slot then shown[slot] = (shown[slot] or 0) + 1 end
			end
		end
		for slot, count in pairs(M.rangeRefs) do
			eq(count, shown[slot] or 0, ("%s: range checks asked for slot %d"):format(what, slot))
		end
		for slot, count in pairs(shown) do
			eq(M.rangeRefs[slot], count, ("%s: slot %d is on show and watched"):format(what, slot))
		end
	end
	Check("at login")
	for turn = 1, 7 do
		M.MouseClick(turn % 3 == 0 and M.frames.FreeControlPagePrev or M.frames.FreeControlPageNext)
		Check("after turn " .. turn)
	end
	SlashCmdList.FREECONTROL("off")
	for slot, count in pairs(M.rangeRefs) do eq(count, 0, "switched off, nothing is watched: slot " .. slot) end
end)

test("a cooldown and a proc on another page show the moment that page is turned to", function()
	Load()
	M.actions[213] = { texture = "frost", spell = 116, cooldown = { M.now, 8 } }
	M.spellNames[116] = "Frostbolt"
	M.overlayed[116] = true
	local button = M.frames.FreeControlButton1_1
	eq(button.fc.cooldown.__cooldown, nil, "nothing on page 1")
	M.EnterCombat()
	M.MouseClick(M.frames.FreeControlPageNext)
	truthy(button.fc.cooldown.__cooldown, "the sweep is there on page 2")
	eq(button.fc.proc:GetAlpha(), 1, "and the glow")
	M.MouseClick(M.frames.FreeControlPagePrev)
	eq(button.fc.cooldown.__cooldown, nil, "gone again on page 1")
	eq(button.fc.proc:GetAlpha(), 0, "with the glow")
	M.LeaveCombat()
end)

test("a button held while the page turns is let go by the button it was pressed on", function()
	M.userBindings = { PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton" }
	Load()
	M.actions[182] = { texture = "one" }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 182)
	local fc = M.frames.FreeControlButton0_2.fc
	M.KeyDown("PADDUP")
	eq(fc.pressShade:GetAlpha(), 1, "held")
	M.Tap("PADRSHOULDER")
	M.KeyUp("PADDUP")
	M.Advance(0.3)
	eq(fc.pressShade:GetAlpha(), 0, "not left looking held")
	eq(Used(), "182", "and it cast once, from the page it was pressed on")
end)

test("the arrows say what they do and which button does it", function()
	Load()
	local next = M.frames.FreeControlPageNext
	next:GetScript("OnEnter")(next)
	eq(GameTooltip.lines[1], "Next page", "title")
	truthy(GameTooltip.lines[2]:find("Page 1 of 3"), "where the bar is")
	truthy(GameTooltip.lines[3]:find("No button does this yet.*Other buttons"), "and where to give it a button")
	M.userBindings = { PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton" }
	next:GetScript("OnEnter")(next)
	truthy(GameTooltip.lines[3]:find("^RB does this"), "or the button that has the job, by the name printed on it")
	local prev = M.frames.FreeControlPagePrev
	prev:GetScript("OnEnter")(prev)
	eq(GameTooltip.lines[1], "Previous page", "the other arrow")
	prev:GetScript("OnLeave")(prev)
	eq(GameTooltip.owner, nil, "tooltip put away")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Page buttons: next page is on PADRSHOULDER, previous page on no button"), "status lists them too")
end)

---------------------------------------------------------------------------
-- Stances and forms, with pages
---------------------------------------------------------------------------
test("a stance changes the buttons on its own page only; the other pages are the same in every stance", function()
	Load()
	M.EnterCombat()
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "page 1, in stealth: the right set changes")
	M.MouseClick(M.frames.FreeControlPageNext)
	ShowsPage(2, "page 2 in stealth is page 2")
	M.MouseClick(M.frames.FreeControlPageNext)
	ShowsPage(3, "page 3 in stealth is page 3")
	M.ShapeshiftTo(nil)
	ShowsPage(3, "and out of it")
	M.ShapeshiftTo("Stealth")
	M.MouseClick(M.frames.FreeControlPageNext)
	eq(Slots(2), "265 266 267 268 269 270 271 272", "back on page 1, the stance set is there again")
	eq(KeySlots(2), "265 266 267 268 269 270 271 272", "for the keys as well")
	M.LeaveCombat()
end)

test("the stance page is the one the Gamepad options put the stance bar on", function()
	M.cvars.GamepadStanceBarOverride = "6" -- page 2, left bar
	Load()
	eq(ns.Layout.GetStancePage(), 2, "page 2")
	M.ShapeshiftTo("Stealth")
	ShowsPage(1, "page 1 is left alone")
	M.MouseClick(M.frames.FreeControlPageNext)
	eq(Slots(1), "265 266 267 268 269 270 271 272", "on page 2 the left set changes")
	eq(Slots(2), PAGE[2][2], "and the right set does not")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Changes with your stance or form %(setting: auto%): LT set, on page 2"), "status says where")
	M.cvars.GamepadStanceBarOverride = "9" -- page 3, top bar: no set there can change
	ns.RequestRefresh()
	eq(Slots(1), PAGE[2][1], "a stance bar on the top bar means nothing changes")
	SlashCmdList.FREECONTROL("stance rt")
	eq(ns.Layout.GetStancePage(), 3, "a set picked by hand changes on the page the option names")
	M.MouseClick(M.frames.FreeControlPageNext)
	eq(Slots(2), "265 266 267 268 269 270 271 272", "there it is")
end)

test("a Druid's pages: the first follows the form, the other two never do", function()
	M.class = "DRUID"
	Load()
	M.EnterCombat()
	M.ShapeshiftTo("Cat Form")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "page 1 in Cat: right set")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set")
	eq(Slots(0), "81 82 83 84 - - - -", "D-pad")
	eq(Slots(3), PAGE[1][3], "the both-triggers set stays")
	M.MouseClick(M.frames.FreeControlPageNext)
	ShowsPage(2, "page 2 in Cat")
	M.ShapeshiftTo("Bear Form")
	ShowsPage(2, "page 2 in Bear")
	M.MouseClick(M.frames.FreeControlPagePrev)
	eq(Slots(2), "281 282 283 284 285 286 287 288", "page 1 in Bear: right set")
	eq(Slots(1), "97 98 99 100 101 102 103 104", "left set")
	eq(Slots(0), "105 106 107 108 - - - -", "D-pad")
	M.ShapeshiftTo("Travel Form")
	ShowsPage(1, "Travel form has no bar of its own: the caster's buttons")
	M.ShapeshiftTo("Moonkin Form")
	eq(Slots(1), "109 110 111 112 113 114 115 116", "Moonkin has")
	M.ShapeshiftTo(nil)
	ShowsPage(1, "caster again")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "all of it in a fight, with nothing refused")
end)

test("a Druid who logs in in a form sees that form's buttons from the start", function()
	M.class = "DRUID"
	M.form, M.bonusbar = 3, 1 -- Cat
	Load()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "right set")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "left set")
	eq(KeySlots(1), "73 74 75 76 77 78 79 80", "and the keys with them, before anything else has happened")
	M.Tap("PADDLEFT")
	eq(Used(), "81", "the D-pad casts the form's slot")
end)

test("what is dropped on a button in a form stays in that form", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.ShapeshiftTo("Cat Form")
	local button = M.frames.FreeControlButton1_1
	M.SetCursor({ kind = "spell", spell = 1082 })
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 73, "dropped into the Cat slot the button shows")
	eq(button.fc.icon:GetTexture(), "spell 1082", "and drawn there")
	M.ShapeshiftTo("Bear Form")
	eq(button.fc.hasAction, false, "not there in Bear")
	M.ShapeshiftTo(nil)
	eq(button.fc.hasAction, false, "nor as a caster")
	M.ShapeshiftTo("Cat Form")
	eq(button.fc.icon:GetTexture(), "spell 1082", "there again in Cat")
end)

test("a shapeshift dropped on a button that changes with the form is pointed out, once for the character", function()
	M.class = "DRUID"
	Load()
	M.printed = {}
	M.actions[193] = { texture = "cat", spell = 768 } -- Cat Form on RT + D-pad Left, as a caster
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	truthy(Printed("Cat Form is on RT %+ D%-pad Left, a button that changes with your stance or form"), "said when it happens")
	truthy(Printed("It shows there in every one of them, until you put something else on that button while you are in one"), "with how that works")
	truthy(Printed("A button can also be given a stance for good: click a no%-trigger button on the bar, or see Other buttons"), "and where a stance can have a button of its own")
	M.printed = {}
	M.actions[194] = { texture = "bear", spell = 5487 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	eq(#M.printed, 0, "and not again for that character")
	M.guid = "Player-1-00000002"
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	truthy(Printed("Bear Form is on RT %+ D%-pad Up"), "another character is told in turn")
end)

test("a shapeshift where it is safe, or an ordinary spell where it is not, is not pointed out", function()
	M.class = "DRUID"
	Load()
	M.printed = {}
	M.actions[201] = { texture = "cat", spell = 768 } -- on the both-triggers set
	M.Fire("ACTIONBAR_SLOT_CHANGED", 201)
	M.actions[193] = { texture = "wrath", spell = 5176 } -- not a form, on a button that changes
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.MouseClick(M.frames.FreeControlPageNext)
	M.actions[221] = { texture = "cat", spell = 768 } -- on page 2, which no form changes
	M.Fire("ACTIONBAR_SLOT_CHANGED", 221)
	eq(#M.printed, 0, "nothing said")
	eq(next(ns.db.formNotes), nil, "and nothing used up")
end)

test("a class with no stances is told nothing about shapeshifts, and a broken record of it is dropped", function()
	M.class = "MAGE"
	Load({ stanceSet = "all", formNotes = { ["Player-1-00000009"] = "yes", ["Player-1-00000008"] = true } })
	eq(ns.db.formNotes["Player-1-00000009"], nil, "a saved value that makes no sense is dropped")
	eq(ns.db.formNotes["Player-1-00000008"], true, "a good one is kept")
	M.printed = {}
	M.actions[193] = { texture = "frost", spell = 116 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	eq(#M.printed, 0, "nothing said")
end)

-- Every class the classic rules give a stance or form, and clients that might number them
-- differently: nobody here has seen which Forever is.
local VARIANTS = {
	{ name = "Druid", class = "DRUID" },
	{ name = "Druid whose Prowl has a bar of its own", class = "DRUID", forms = {
		{ "Bear Form", 5487, 3 }, { "Aquatic Form", 1066, 0 }, { "Cat Form", 768, 1 }, { "Prowl", 5215, 2 }, { "Travel Form", 783, 0 }, { "Moonkin Form", 24858, 4 } } },
	{ name = "Druid whose every form has a bar, the fifth among them", class = "DRUID", forms = {
		{ "Bear Form", 5487, 3 }, { "Aquatic Form", 1066, 5 }, { "Cat Form", 768, 1 }, { "Travel Form", 783, 2 }, { "Moonkin Form", 24858, 4 } } },
	{ name = "Warrior", class = "WARRIOR" },
	{ name = "Rogue", class = "ROGUE" },
	{ name = "Priest", class = "PRIEST" },
	{ name = "Mage", class = "MAGE" },
}

-- What a button should show, from the rules as the settings page states them. This is written
-- out again on purpose, without the addon's own layout code, so that the two can disagree.
local function Expected(class, choice, option, page, bar)
	local optionPage, optionSet = 1, nil
	if option >= 2 and option <= 4 then
		optionSet = option - 1
	elseif option >= 5 then
		optionPage = math.floor((option - 5) / 4) + 2
		optionSet = (option - 5) % 4
		if optionSet == 0 then optionSet = nil end
	end
	local first, pair, dpad
	if choice == "auto" then
		first, pair, dpad = optionSet, class == "DRUID", class == "DRUID"
	elseif choice == "ltrt" or choice == "all" then
		first, pair, dpad = optionSet, true, choice == "all"
	elseif choice ~= "none" then
		first = ({ lt = 1, rt = 2, both = 3 })[choice]
	end
	if pair and first ~= 1 and first ~= 2 then first = 2 end
	local second = pair and (first == 2 and 1 or 2) or nil
	local changing = bar >= 1 and bar <= 5 and page == optionPage
	local slots = {}
	for set = 0, 3 do
		slots[set] = {}
		for index = 1, 8 do
			local unit = set * 8 + index
			local slot
			if set == 0 and index > 4 then
				slot = nil -- commands, by default
			elseif changing and set == first then
				slot = 181 + 84 + (bar - 1) * 8 + index - 1
			elseif changing and set == second then
				slot = 73 + (bar - 1) * 12 + index - 1
			elseif changing and dpad and set == 0 then
				slot = 73 + (bar - 1) * 12 + 8 + index - 1
			else
				slot = 181 + 28 * (page - 1) + (unit > 8 and unit - 5 or unit - 1)
			end
			slots[set][index] = slot
		end
	end
	return slots
end

test("every class, every stance setting, every page, every form: each button shows and casts the slot the rules give it", function()
	Load()
	local states = 0
	local function CheckState(variant, choice, option, what)
		local page = ns.db.page
		local expected = Expected(variant.class, choice, option, page, M.bonusbar)
		local seen = {}
		for set = 0, 3 do
			for index = 1, 8 do
				local button = M.frames[("FreeControlButton%d_%d"):format(set, index)]
				local key = M.frames[("FreeControlKey%d_%d"):format(set, index)]
				local slot = expected[set][index]
				local where = ("%s, button %d/%d"):format(what, set, index)
				eq(ns.Buttons:GetSlot(set, index), slot, where .. ": the picture")
				if slot then
					eq(key:GetAttribute("action"), slot, where .. ": the key")
					eq(button:GetAttribute("action"), slot, where .. ": the button under the mouse")
					eq(seen[slot], nil, where .. ": a slot on show twice")
					seen[slot] = true
					eq(M.rangeRefs[slot], 1, where .. ": its range is watched once")
				end
			end
		end
		for slot, count in pairs(M.rangeRefs) do
			eq(count, seen[slot] and 1 or 0, what .. ": range checks for slot " .. slot)
		end
		states = states + 1
	end
	for _, variant in ipairs(VARIANTS) do
		M.class, M.forms = variant.class, variant.forms
		local forms = M.GetForms()
		for _, choice in ipairs(ns.Layout.STANCE_CHOICES) do
			for _, option in ipairs({ 1, 2, 3, 4, 5, 6, 11, 12 }) do
				M.Shapeshift(0)
				M.cvars.GamepadStanceBarOverride = tostring(option)
				ns.db.stanceSet = choice
				ns.db.page = 1
				ns.Refresh()
				local label = ("%s, stance sets %s, Gamepad option %d"):format(variant.name, choice, option)
				-- Out of a fight and in one; every form on every page, and back out again.
				for round = 1, 2 do
					if round == 2 then M.EnterCombat() end
					for page = 1, 3 do
						for form = 0, #forms do
							M.Shapeshift(form)
							CheckState(variant, choice, option, ("%s, page %d, form %d%s"):format(label, page, form, round == 2 and ", in combat" or ""))
						end
						M.Shapeshift(0)
						CheckState(variant, choice, option, label .. ", out of every form again")
						M.MouseClick(M.frames.FreeControlPageNext)
					end
					if round == 2 then M.LeaveCombat() end
				end
			end
		end
	end
	truthy(states > 5000, "looked at a few thousand states: " .. states)
	eq(#M.luaErrors, 0, "and nothing was refused or went wrong in any of them")
end)

test("in every form a key casts exactly what its button shows, whichever trigger is held", function()
	Load()
	for _, variant in ipairs(VARIANTS) do
		M.class, M.forms = variant.class, variant.forms
		ns.db.stanceSet = "auto"
		ns.Refresh()
		M.EnterCombat()
		for form = 0, #M.GetForms() do
			M.Shapeshift(form)
			for set = 0, 3 do
				if set == 1 or set == 3 then M.KeyDown("PADLTRIGGER") end
				if set == 2 or set == 3 then M.KeyDown("PADRTRIGGER") end
				for index = 1, 8 do
					local slot = ns.Buttons:GetSlot(set, index)
					if slot then
						M.used = {}
						M.Tap(ns.db.keys[index])
						eq(Used(), tostring(slot), ("%s, form %d, set %d, button %d"):format(variant.name, form, set, index))
					end
				end
				M.KeyUp("PADRTRIGGER")
				M.KeyUp("PADLTRIGGER")
			end
		end
		M.Shapeshift(0)
		M.LeaveCombat()
	end
end)

test("no two forms share a button's slot, and what a form without a bar shows is what no form shows", function()
	M.class = "DRUID"
	Load()
	local function Snapshot()
		local out = {}
		for set = 0, 3 do
			for index = 1, 8 do out[#out + 1] = ns.Buttons:GetSlot(set, index) or 0 end
		end
		return out
	end
	local caster = Snapshot()
	local byBar = {}
	for index, form in ipairs(M.GetForms()) do
		M.Shapeshift(index)
		local now = Snapshot()
		if form[3] == 0 then
			for i = 1, #now do eq(now[i], caster[i], form[1] .. " has no bar: button " .. i) end
		else
			byBar[form[1]] = now
		end
	end
	for name, slots in pairs(byBar) do
		for other, otherSlots in pairs(byBar) do
			if name ~= other then
				for i = 1, #slots do
					if slots[i] ~= caster[i] then
						truthy(slots[i] ~= otherSlots[i], ("%s and %s keep button %d apart"):format(name, other, i))
					end
				end
			end
		end
		local changed = 0
		for i = 1, #slots do
			if slots[i] ~= caster[i] then changed = changed + 1 end
		end
		eq(changed, 20, name .. ": two sets of eight and the D-pad change, the other twelve do not")
	end
end)

test("switched off in a form and on again, the bar comes back in that form", function()
	M.class = "DRUID"
	Load()
	M.ShapeshiftTo("Bear Form")
	SlashCmdList.FREECONTROL("off")
	eq(#M.drivers, 0, "no driver is left running while it is off")
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.FREECONTROL("on")
	eq(Slots(1), "73 74 75 76 77 78 79 80", "the form the character is in now")
	eq(KeySlots(1), "73 74 75 76 77 78 79 80", "keys too")
end)

test("one driver follows the stance for the whole bar, and none is left when nothing changes", function()
	M.class = "DRUID"
	Load()
	eq(#M.drivers, 1, "one driver, on the secure header")
	eq(M.drivers[1].frame, M.frames.FreeControlHeader, "that frame")
	eq(M.drivers[1].values, "[bonusbar:1] 1; [bonusbar:2] 2; [bonusbar:3] 3; [bonusbar:4] 4; [bonusbar:5] 5; 0", "asking which stance bar is up")
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.FREECONTROL("stance none")
	eq(#M.drivers, 0, "none with nothing to change")
	ShowsPage(1, "and the buttons are back on their plain slots, form or no form")
	M.ShapeshiftTo("Bear Form")
	ShowsPage(1, "and stay there")
end)

test("the stance sets choice says what it comes to on this character", function()
	M.class = "DRUID"
	Load()
	Open(ns.Options.panel)
	local button
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Automatic" then button = frame end
	end
	button:GetScript("OnEnter")(button)
	eq(GameTooltip.lines[1], "Stance sets", "title")
	truthy(GameTooltip.lines[2]:find("On this character: RT set, LT set and the D%-pad, on page 1%.$"), "a Druid on automatic")
	truthy(GameTooltip.lines[2]:find("They change on one page only"), "with the rule about pages")
	eq(GameTooltip.lines[2]:find("regular action bars as the slots"), nil, "and not a word about a setup the player is not using")
	SlashCmdList.FREECONTROL("slots bars")
	button:GetScript("OnEnter")(button)
	truthy(GameTooltip.lines[2]:find("With the regular action bars as the slots, Automatic changes nothing"), "and why nothing does with the regular bars")
	truthy(GameTooltip.lines[2]:find("On this character: nothing%.$"), "said plainly")
end)

---------------------------------------------------------------------------
-- The Other buttons page
---------------------------------------------------------------------------
-- The client's menu system, as far as the settings pages use it: the last menu opened is kept,
-- with its entries in order. An entry is picked with Pick(menu, "its label").
local function UseMenus()
	local menus = {}
	MenuUtil = {
		CreateContextMenu = function(owner, generator)
			local root = { items = {}, owner = owner }
			function root:CreateRadio(text, isSelected, onSelect)
				self.items[#self.items + 1] = { text = text, isSelected = isSelected, onSelect = onSelect }
			end
			function root:CreateButton(text, onClick)
				self.items[#self.items + 1] = { text = text, onSelect = onClick, plain = true }
			end
			generator(owner, root)
			menus.last = root
		end,
	}
	return menus
end

local function Pick(menu, label)
	for _, item in ipairs(menu.items) do
		if item.text == label then
			item.onSelect()
			return
		end
	end
	error("the menu has no entry called " .. label, 2)
end

local function Selected(menu)
	for _, item in ipairs(menu.items) do
		if item.isSelected and item.isSelected() then return item.text end
	end
	return nil
end

-- The rows of the Other buttons page: [name printed on the row] = the button showing its job.
local function ButtonRows()
	local panel = ns.Options.buttonsPanel
	Open(panel)
	local rows, order = {}, {}
	local labels = {}
	for _, text in ipairs(panel.__texts) do labels[#labels + 1] = text end
	-- Every row made a label and then a button; the buttons are the panel's children in that order.
	local buttons = {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Sync then buttons[#buttons + 1] = frame end
	end
	-- The row labels are the panel's texts that sit where a row's label sits: four in from the
	-- left column, six down from the row's top.
	local index = 0
	for _, text in ipairs(labels) do
		local point = text.calls.SetPoint
		if point and point[1] == "TOPLEFT" and point[2] == 20 and text.kind == "FontString" and text ~= panel.__texts[1] and buttons[index + 1]
			and buttons[index + 1].__calls.SetPoint[3] == point[3] + 4 then
			index = index + 1
			local name = text:GetText() or ""
			rows[name] = buttons[index]
			order[#order + 1] = name
		end
	end
	return rows, order
end

test("the Other buttons page lists the controller's ordinary buttons with what each one does", function()
	M.userBindings = { PADRSHOULDER = "TARGETNEARESTENEMY", PADFORWARD = "TOGGLEGAMEMENU", PADBACK = "SOMETHINGELSE" }
	Load()
	eq(M.subcategories[2].GetID(), "Other buttons", "a page of its own under FreeControl")
	eq(M.subcategories[2].parent, M.category, "in the game's list of addon settings")
	local rows, order = ButtonRows()
	eq(table.concat(order, ", "), "LB, RB, Left stick click, Right stick click, Back, Start, Paddle 1, Paddle 2, Paddle 3, Paddle 4, ", "ten buttons by the names printed on them, and the row for any other")
	eq(rows.RB:GetText(), "Target nearest enemy", "a button with a job shows it")
	eq(rows.Start:GetText(), "Cancel / game menu", "another")
	eq(rows.Back:GetText(), "<SOMETHINGELSE>", "a job that is not in the list shows by the name the game gives it")
	eq(rows["Paddle 1"]:GetText(), "Nothing", "a button with no job says so")
	eq(rows.LB:GetText(), "Stand in for the Ctrl key", "the left bumper is the game's Ctrl key unless told otherwise, and the page says so")
	eq(rows[""]:IsShown(), false, "the row for another button is empty until one is pressed")
end)

test("picking a job gives the button a key binding of the player's own, and saves it", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	local row = rows.RB
	row:GetScript("OnClick")(row)
	eq(Selected(menus.last), "Nothing", "the menu marks what the button does now")
	M.printed = {}
	Pick(menus.last, "FreeControl: next page")
	eq(M.userBindings.PADRSHOULDER, "CLICK FreeControlPageNext:LeftButton", "bound")
	eq(M.savedBindings[#M.savedBindings], 1, "and saved in the binding set in use, as the Key Bindings screen does")
	truthy(Printed("RB now does this: FreeControl: next page%."), "chat says what happened")
	eq(row:GetText(), "FreeControl: next page", "the row shows it")
	eq(Selected(menus.last), "FreeControl: next page", "and so does the menu")
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	eq(ns.db.page, 2, "the button turns the page, in a fight")
	M.LeaveCombat()
	row:GetScript("OnClick")(row)
	M.printed = {}
	Pick(menus.last, "Nothing")
	eq(M.userBindings.PADRSHOULDER, nil, "Nothing takes the binding away")
	truthy(Printed("RB now does nothing%."), "and says so")
	eq(#M.savedBindings, 2, "saved again")
end)

test("the list of jobs: the pages, the mouse pointer, the game's common commands, and the way to everything else", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	rows["Paddle 2"]:GetScript("OnClick")(rows["Paddle 2"])
	local labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	eq(table.concat(labels, " | "), "Nothing | FreeControl: next page | FreeControl: previous page | FreeControl: hold for page 2 | FreeControl: hold for page 3 | Interact (loot, talk, use) | Jump | Cancel / game menu | Target nearest enemy | Target previous enemy | Target nearest friend | Target yourself | Start attacking | Auto-run | Mouse pointer on / off | World map | Bags | Stance or form: Stealth | Target your target's target | Target party member 1 | Target party member 2 | Target party member 3 | Target party member 4 | Ping (hold for the wheel) | Character | Spellbook | Talents | Quest log | Friends and guild | Dismount | Sit or stand | Target next party member | Target previous party member | Target first party member | Target last party member | Invite target | Ask to join target's group | Leave party | Accept group invite or request | Target's menu (inspect, mark, ...) | Loot roll: Need | Loot roll: Greed | Loot roll: Pass | Back to the no-trigger set | Something else...", "in this order, with the character's own stances among them")
	eq(menus.last.items[#menus.last.items].plain, true, "the last is something to do, not a job to have")
	Pick(menus.last, "Mouse pointer on / off")
	eq(M.userBindings.PADPADDLE2, "CLICK FreeControlMouse:LeftButton", "the mouse button can go on any button")
	M.Tap("PADPADDLE2")
	eq(M.PointerVisible(), true, "and brings the pointer out from there")
	rows["Paddle 2"]:GetScript("OnClick")(rows["Paddle 2"])
	Pick(menus.last, "Something else...")
	eq(M.opened[#M.opened], "Keybindings", "Something else opens the game's Key Bindings screen")
	eq(M.userBindings.PADPADDLE2, "CLICK FreeControlMouse:LeftButton", "and leaves the button as it was")
end)

test("a client with no stick pointer is not offered the mouse pointer as a job", function()
	local menus = UseMenus()
	SetGamePadCursorControl = nil
	Load()
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	for _, item in ipairs(menus.last.items) do
		truthy(item.text ~= "Mouse pointer on / off", "not in the list")
	end
end)

test("the left bumper stops being the Ctrl key when it is given a job, and is Ctrl again when the job is taken away", function()
	local menus = UseMenus()
	Load()
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "the game's own setting, left alone so far")
	eq(M.KeyDown("PADLSHOULDER"), "modifier", "so a press of the bumper is not a button press at all")
	M.KeyUp("PADLSHOULDER")
	local rows = ButtonRows()
	local row = rows.LB
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[1], "LB", "the tooltip is headed by the button's name")
	truthy(GameTooltip.lines[2]:find("stand%-in for the Ctrl key %(its GamePadEmulateCtrl setting%)"), "and says what the game is doing with it")
	row:GetScript("OnClick")(row)
	eq(Selected(menus.last), "Stand in for the Ctrl key", "that is what it does now")
	M.printed = {}
	Pick(menus.last, "FreeControl: previous page")
	eq(M.cvars.GamePadEmulateCtrl, "none", "with a job it is a plain button")
	eq(ns.db.cvarBackup.GamePadEmulateCtrl, "PADLSHOULDER", "and the player's own setting is kept for later")
	truthy(Printed("LB now does this: FreeControl: previous page%. It no longer stands in for the Ctrl key while FreeControl is active%."), "chat says both")
	eq(row:GetText(), "FreeControl: previous page", "the row shows the job")
	M.Tap("PADLSHOULDER")
	eq(ns.db.page, 3, "and the bumper turns the page")
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[2]:find("stand%-in"), nil, "nothing more about Ctrl in the tooltip")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "switched off, the game has its setting back")
	SlashCmdList.FREECONTROL("on")
	eq(M.cvars.GamePadEmulateCtrl, "none", "and on again it is a plain button again")
	row:GetScript("OnClick")(row)
	eq(menus.last.items[1].text, "Nothing", "the first choice has its plain name while the bumper is a plain button")
	M.printed = {}
	Pick(menus.last, "Nothing")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "without a job it stands in for Ctrl again")
	truthy(Printed("LB has no job of its own now, and stands in for the Ctrl key again, as the game has it set%.$"), "which chat says, and whose doing it is")
	eq(row:GetText(), "Stand in for the Ctrl key", "and the row")
	eq(next(ns.db.plainKeys), nil, "nothing is left over")
end)

test("a page arrow bound in the game's Key Bindings screen works on the left bumper too", function()
	Load()
	SetBinding("PADLSHOULDER", "CLICK FreeControlPagePrev:LeftButton") -- what the Key Bindings screen does
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "nothing yet: the client is still in the middle of the change")
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "none", "a moment later the bumper is a plain button")
	M.Tap("PADLSHOULDER")
	eq(ns.db.page, 3, "and turns the page")
	SetBinding("PADLSHOULDER", "TOGGLEWORLDMAP")
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "bound to something of the game's own there, it is the player's business again")
	SetBinding("PADLSHOULDER", nil)
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and unbound")
end)

test("bindings that change in a fight, or while FreeControl is off, do not touch the game's settings", function()
	Load()
	SlashCmdList.FREECONTROL("off")
	M.userBindings.PADLSHOULDER = "CLICK FreeControlPagePrev:LeftButton"
	M.Fire("UPDATE_BINDINGS")
	M.Advance(0.01)
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "off: left alone")
	SlashCmdList.FREECONTROL("on")
	eq(M.cvars.GamePadEmulateCtrl, "none", "on: the bumper has one of FreeControl's jobs, so it is a plain button")
	M.EnterCombat()
	for _ = 1, 5 do M.Fire("UPDATE_BINDINGS") end -- the client says this for its own reasons too
	M.Advance(0.01)
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "nothing is attempted in a fight")
end)

test("a job cannot be given in a fight", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	M.EnterCombat()
	M.printed = {}
	Pick(menus.last, "Jump")
	truthy(Printed("Key bindings cannot be changed in combat"), "said")
	eq(M.userBindings.PADRSHOULDER, nil, "and nothing is bound")
	eq(#M.savedBindings, 0, "or saved")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "no protected call was tried")
end)

test("a client that will not make the binding is reported, and the row stays as it was", function()
	local menus = UseMenus()
	Load()
	M.refuseBinding = true
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	M.printed = {}
	Pick(menus.last, "Jump")
	truthy(Printed("The game would not bind RB to that"), "said")
	eq(#M.savedBindings, 0, "nothing saved")
	eq(rows.RB:GetText(), "Nothing", "the row is unchanged")
	eq(ns.db.plainKeys.PADRSHOULDER, nil, "and the button is not taken for one with a job")
end)

test("a button FreeControl uses itself says so instead of offering jobs", function()
	local menus = UseMenus()
	Load({ modKeys = { "PADLSHOULDER", "PADRTRIGGER" } })
	local rows = ButtonRows()
	eq(rows.LB:GetText(), "FreeControl's left trigger", "the left bumper is the left trigger here")
	M.printed = {}
	rows.LB:GetScript("OnClick")(rows.LB)
	eq(menus.last, nil, "no menu")
	truthy(Printed("LB is FreeControl's left trigger, so a key binding on it would never be reached"), "but the reason")
end)

test("any other button or key can be pressed to give it a job", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	local find
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Press it..." then find = frame end
	end
	truthy(find, "the button that starts listening")
	local catcher = ns.Options.catcher
	eq(catcher:IsShown(), false, "not listening to begin with")
	find:GetScript("OnClick")(find)
	truthy(catcher:IsVisible(), "listening")
	eq(M.KeyDown("LSHIFT"), "caught", "a modifier key on its own")
	M.KeyUp("LSHIFT")
	truthy(catcher:IsVisible(), "is waited through")
	eq(M.KeyDown("PADSOCIAL"), "caught", "a controller button goes to the page, not to its binding")
	M.KeyUp("PADSOCIAL")
	eq(catcher:IsShown(), false, "one press ends the listening")
	local row = rows[""]
	truthy(row:IsShown(), "the button has a row now")
	eq(row:GetText(), "Nothing", "showing its job")
	local named = false
	for _, text in ipairs(ns.Options.buttonsPanel.__texts) do named = named or text:GetText() == "PADSOCIAL" end
	truthy(named, "and named for the button that was pressed")
	row:GetScript("OnClick")(row)
	Pick(menus.last, "World map")
	eq(M.userBindings.PADSOCIAL, "TOGGLEWORLDMAP", "which can be changed like any other")
	eq(row:GetText(), "World map", "and shows")

	find:GetScript("OnClick")(find)
	M.Tap("ESCAPE")
	eq(catcher:IsShown(), false, "Escape ends the listening")
	eq(ns.Options.caughtKey, "PADSOCIAL", "and changes nothing")
	find:GetScript("OnClick")(find)
	catcher:GetScript("OnMouseDown")(catcher, "LeftButton")
	eq(catcher:IsShown(), false, "so does a click")
	find:GetScript("OnClick")(find)
	M.Tap("F")
	eq(ns.Options.caughtKey, "F", "a key on the keyboard works the same way")
	find:GetScript("OnClick")(find)
	M.Tap("PAD1")
	eq(row:GetText(), "FreeControl's A", "one of FreeControl's own buttons is named as that")

	M.EnterCombat()
	M.printed = {}
	find:GetScript("OnClick")(find)
	eq(catcher:IsShown(), false, "no listening in a fight")
	truthy(Printed("Key bindings cannot be changed in combat"), "with the reason")
	M.LeaveCombat()
end)

test("a click button's row says it is a mouse button while the pointer is out", function()
	Load()
	local rows = ButtonRows()
	local row = rows["Left stick click"]
	row:GetScript("OnEnter")(row)
	truthy(GameTooltip.lines[2]:find("While the mouse pointer is out it is the left mouse button instead"), "left click")
	row = rows["Right stick click"]
	row:GetScript("OnEnter")(row)
	truthy(GameTooltip.lines[2]:find("it is the right mouse button instead"), "right click")
	row = rows.Start
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[2]:find("mouse button"), nil, "not said of a button that is not one")
end)

test("the rows follow bindings made somewhere else while the page is open, and only then", function()
	Load()
	local rows = ButtonRows()
	SetBinding("PADRSHOULDER", "JUMP")
	eq(rows.RB:GetText(), "Jump", "open: the row follows")
	ns.Options.buttonsPanel:Hide()
	SetBinding("PADRSHOULDER", "TOGGLEAUTORUN")
	eq(rows.RB:GetText(), "Jump", "closed: nothing is redrawn")
	Open(ns.Options.buttonsPanel)
	eq(rows.RB:GetText(), "Auto-run", "and it is brought up to date when opened")
end)

test("the main page and /fc buttons lead to the Other buttons page, and the Key Bindings screen is one click from it", function()
	Load()
	Open(ns.Options.panel)
	local toButtons
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Other buttons..." then toButtons = frame end
	end
	truthy(toButtons, "a button on the main page")
	toButtons:GetScript("OnClick")(toButtons)
	eq(M.opened[#M.opened], "Other buttons", "opens the page")
	M.opened = {}
	SlashCmdList.FREECONTROL("buttons")
	eq(M.opened[1], "Other buttons", "/fc buttons does the same")
	Open(ns.Options.buttonsPanel)
	local toBindings
	for _, frame in ipairs(M.all) do
		if frame:GetText() == "Open Key Bindings" then toBindings = frame end
	end
	toBindings:GetScript("OnClick")(toBindings)
	eq(M.opened[#M.opened], "Keybindings", "the game's own screen")
	local found = false
	for _, text in ipairs(ns.Options.panel.__texts) do
		found = found or (text:GetText() or ""):find("bumpers, stick clicks, Start, Back and paddles stay ordinary buttons") ~= nil
	end
	truthy(found, "and the main page says in so many words that those buttons are the player's own")
end)

test("without the menu system a row steps through the jobs, and never onto the way out", function()
	Load()
	local rows = ButtonRows()
	local row = rows.RB
	local seen = {}
	for _ = 1, #ns.Layout.COMMANDS + #ns.Layout.MORE_JOBS + #ns.Layout.OWN_JOBS + 2 do
		row:GetScript("OnClick")(row)
		seen[#seen + 1] = M.userBindings.PADRSHOULDER or "-"
	end
	eq(seen[1], "CLICK FreeControlPageNext:LeftButton", "first the next job in the list")
	eq(#M.opened, 0, "the Key Bindings screen is never opened by stepping")
	local back = false
	for _, value in ipairs(seen) do back = back or value == "-" end
	truthy(back, "and it comes round to nothing again")
end)

test("saved notes about plain buttons that make no sense are dropped", function()
	Load({ plainKeys = { PADRSHOULDER = true, padlshoulder = true, PADBACK = "yes", [5] = true } })
	eq(ns.db.plainKeys.PADRSHOULDER, true, "a good one is kept")
	eq(ns.db.plainKeys.padlshoulder, nil, "a name in the wrong case is not a button")
	eq(ns.db.plainKeys.PADBACK, nil, "nor is a value that is not yes")
	eq(ns.db.plainKeys[5], nil, "nor a number")
end)

---------------------------------------------------------------------------
-- A shapeshift on a button that changes with the form
---------------------------------------------------------------------------
test("a shapeshift on a button that changes with the form stays there in every form with nothing of its own on it", function()
	M.class = "DRUID"
	Load()
	M.actions[193] = { texture = "cat", spell = 768 }  -- Cat Form on RT + D-pad Left, as a caster
	M.actions[194] = { texture = "wrath", spell = 5176 } -- an ordinary spell next to it
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	M.Advance(0.01)
	M.EnterCombat()
	M.ShapeshiftTo("Cat Form")
	eq(Slots(2), "193 266 267 268 269 270 271 272", "in Cat the shapeshift is still on its button; the rest of the set is Cat's own")
	eq(KeySlots(2), "193 266 267 268 269 270 271 272", "for the key as well")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADRTRIGGER")
	eq(Used(), "193", "and the key casts it: the way out of the form is where it was put")
	M.ShapeshiftTo("Bear Form")
	eq(Slots(2), "193 282 283 284 285 286 287 288", "the same in Bear")
	M.ShapeshiftTo(nil)
	eq(Slots(2), "193 194 195 196 197 198 199 200", "and as a caster nothing has changed")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "all in a fight, nothing refused")
end)

test("what is dropped on a kept shapeshift in a form becomes the form's own, and covers it in that form only", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.actions[193] = { texture = "cat", spell = 768 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Cat Form")
	local button = M.frames.FreeControlButton2_1
	eq(button.fc.slot, 193, "kept")
	button:GetScript("OnEnter")(button)
	truthy(GameTooltip.lines[#GameTooltip.lines]:find("A stance or form you put on this button elsewhere"), "the tooltip says why it is there")
	M.SetCursor({ kind = "spell", spell = 1082 }) -- Claw
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 265, "dropped into Cat's own slot for the button, not onto the shapeshift")
	eq(M.actions[193].spell, 768, "which is untouched")
	M.Advance(0.01)
	eq(button.fc.slot, 265, "Cat now has its own action there")
	eq(button.fc.icon:GetTexture(), "spell 1082", "and shows it")
	button:GetScript("OnEnter")(button)
	eq(GameTooltip.lines[#GameTooltip.lines]:find("put on this button elsewhere"), nil, "no note on a button that is the form's own")
	M.ShapeshiftTo("Bear Form")
	eq(button.fc.slot, 193, "Bear has nothing there: the shapeshift is still on show")
	M.ShapeshiftTo("Cat Form")
	M.actions[265] = nil -- taken off again
	M.Fire("ACTIONBAR_SLOT_CHANGED", 265)
	M.Advance(0.01)
	eq(button.fc.slot, 193, "with Cat's own gone the shapeshift is back")
end)

test("only a shapeshift is kept: an ordinary spell gives way, and an empty stance button stays empty", function()
	Load({ stanceSet = "rt" })
	M.actions[193] = { texture = "stealth", spell = 1784 }  -- Stealth
	M.actions[194] = { texture = "strike", spell = 1752 }   -- not a stance
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Fire("ACTIONBAR_SLOT_CHANGED", 194)
	M.Advance(0.01)
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "193 266 267 268 269 270 271 272", "a Rogue's Stealth stays in stealth; the strike next to it gives way")
	eq(M.frames.FreeControlButton2_2.fc.hasAction, false, "to an empty button, as before")
	M.ShapeshiftTo(nil)
	M.actions[193] = { texture = "macro", macro = 7, macroSpell = 1784 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Stealth")
	eq(ns.Buttons:GetSlot(2, 1), 193, "a macro that casts the shapeshift counts as one")
end)

test("what is kept is worked out outside a fight and stands through one", function()
	M.class = "DRUID"
	Load()
	M.EnterCombat()
	M.actions[193] = { texture = "cat", spell = 768 } -- the game changes a slot in mid-fight
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 265, "nothing is looked at or handed over in a fight")
	M.LeaveCombat()
	eq(ns.Buttons:GetSlot(2, 1), 193, "it catches up when the fight ends")
	eq(#M.luaErrors, 0, "and nothing was refused")
end)

test("learning a form makes its button a kept one", function()
	M.class = "DRUID"
	M.forms = { { "Bear Form", 5487, 3 } }
	Load()
	M.actions[193] = { texture = "cat", spell = 768 } -- on the bar before it is a form the game lists
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Bear Form")
	eq(ns.Buttons:GetSlot(2, 1), 281, "not a form of this character's: it gives way")
	M.forms = { { "Bear Form", 5487, 3 }, { "Cat Form", 768, 1 } }
	M.Fire("UPDATE_SHAPESHIFT_FORMS")
	M.Advance(0.01)
	eq(ns.Buttons:GetSlot(2, 1), 193, "learned: it stays")
end)

test("with nothing changing by stance nothing is kept, and switching the stance sets brings it back", function()
	M.class = "DRUID"
	Load()
	M.actions[185] = { texture = "bear", spell = 5487 } -- on the left set
	M.Fire("ACTIONBAR_SLOT_CHANGED", 185)
	M.Advance(0.01)
	local header = M.frames.FreeControlHeader
	eq(header:GetAttribute("fc-keep-1-1-1"), 185, "in Cat the button shows the slot that holds the form")
	eq(header:GetAttribute("fc-keep-3-1-1"), 185, "and in Bear")
	eq(header:GetAttribute("fc-keep-0-1-1"), nil, "as a caster it is the button's own slot: nothing to borrow")
	SlashCmdList.FREECONTROL("stance rt")
	eq(header:GetAttribute("fc-keep-1-1-1"), nil, "the left set no longer changes: nothing to keep")
	SlashCmdList.FREECONTROL("stance auto")
	eq(header:GetAttribute("fc-keep-1-1-1"), 185, "back on automatic")
	M.actions[73] = { texture = "claw", spell = 1082 } -- the game's own Cat bar has something on that button
	M.Fire("ACTIONBAR_SLOT_CHANGED", 73)
	M.Advance(0.01)
	eq(header:GetAttribute("fc-keep-1-1-1"), nil, "Cat has its own: not kept there")
	eq(header:GetAttribute("fc-keep-3-1-1"), 185, "still kept in Bear")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(1, 1), 73, "Cat shows its own")
	M.ShapeshiftTo("Bear Form")
	eq(ns.Buttons:GetSlot(1, 1), 185, "Bear the shapeshift")
end)

test("in a form, a drop on a page that no form changes goes to that page's own slot", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.ShapeshiftTo("Cat Form")
	M.MouseClick(M.frames.FreeControlPageNext)
	local button = M.frames.FreeControlButton1_1
	eq(button.fc.slot, 213, "page 2, left set: the page's slot, Cat or not")
	M.SetCursor({ kind = "spell", spell = 1082 })
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 213, "which is where the drop goes, not into Cat's slots on page 1")
	eq(M.actions[73], nil, "those are untouched")
end)

test("with nothing set to change, status says so and does not call a stance bar unfollowed", function()
	M.class = "DRUID"
	Load({ stanceSet = "none" })
	M.ShapeshiftTo("Cat Form")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Stance bar 1 is up%. Nothing on the bar is set to change with it%."), "said plainly")
	eq(Printed("these differ"), false, "and nothing is flagged")
	M.printed = {}
	SlashCmdList.FREECONTROL("stance auto")
	SlashCmdList.FREECONTROL("stance none")
	M.ShapeshiftTo("Bear Form")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Stance bar 3 is up%. Nothing on the bar is set to change with it%."), "the same after the sets were on for a while")
	eq(Printed("these differ"), false, "still nothing flagged")
	ShowsPage(1, "and the buttons are the plain ones")
end)

test("status does not ask for a mouse button when another button has that job", function()
	local roles = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "pass", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ mouseStep = 2, roles = roles })
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("No button brings the mouse pointer out.*Other buttons"), "none on the bar: status says so, and where else one can be given")
	M.printed = {}
	SetBinding("PADPADDLE1", ns.Bindings.MOUSE_COMMAND)
	SlashCmdList.FREECONTROL("status")
	eq(Printed("No button brings the mouse pointer out"), false, "a paddle has the job: nothing to say")
	eq(GetBindingName(ns.Bindings.MOUSE_COMMAND), "FreeControl: mouse pointer on / off", "and the binding has a name to show")
end)

test("a job given while FreeControl is switched off is bound, and the game's settings wait until it is on", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.FREECONTROL("off")
	local rows = ButtonRows()
	rows.LB:GetScript("OnClick")(rows.LB)
	Pick(menus.last, "World map")
	eq(M.userBindings.PADLSHOULDER, "TOGGLEWORLDMAP", "the binding is the player's own, whatever FreeControl is doing")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "but FreeControl touches no setting of the game's while it is off")
	eq(rows.LB:GetText(), "World map", "the row shows the job")
	SlashCmdList.FREECONTROL("on")
	eq(M.cvars.GamePadEmulateCtrl, "none", "switched on, the bumper is a plain button")
end)

test("a shapeshift already on the bar at login is kept once the game has listed the character's forms", function()
	M.class = "DRUID"
	M.forms = {} -- at login the game has not listed them yet
	M.actions[193] = { texture = "cat", spell = 768 }
	Load()
	M.Advance(0.01)
	local header = M.frames.FreeControlHeader
	eq(header:GetAttribute("fc-keep-1-2-1"), nil, "not known to be a form yet")
	M.forms = nil -- now it has
	M.Fire("PLAYER_ENTERING_WORLD")
	M.Advance(0.01)
	eq(header:GetAttribute("fc-keep-1-2-1"), 193, "kept from then on")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 193, "and there in the form")
end)

test("slots announced all through a fight book one look for when it ends, and start no timers", function()
	M.class = "DRUID"
	Load()
	M.Advance(0.01)
	M.EnterCombat()
	local before = #M.timers
	M.actions[193] = { texture = "cat", spell = 768 }
	for _ = 1, 50 do M.Fire("ACTIONBAR_SLOT_CHANGED", 193) end -- a macro's icon flickering, say
	eq(#M.timers, before, "nothing is scheduled in the fight")
	eq(M.frames.FreeControlHeader:GetAttribute("fc-keep-1-2-1"), nil, "and nothing handed over")
	M.LeaveCombat()
	eq(M.frames.FreeControlHeader:GetAttribute("fc-keep-1-2-1"), 193, "one look when it ends")
	M.actions[193] = nil
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	eq(M.frames.FreeControlHeader:GetAttribute("fc-keep-1-2-1"), nil, "and the usual look after that")
end)

---------------------------------------------------------------------------
-- Tooltips on the settings pages
---------------------------------------------------------------------------
-- Every control on a settings page that answers the mouse, in the order it was made.
local function Hoverable(panel)
	local out = {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame:GetScript("OnEnter") then out[#out + 1] = frame end
	end
	return out
end

test("every control on the settings page has a tooltip with a title and an explanation", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local controls = Hoverable(panel)
	truthy(#controls > 30, "the page's controls: " .. #controls)
	for index, control in ipairs(controls) do
		GameTooltip.lines = {}
		control:GetScript("OnEnter")(control)
		eq(type(GameTooltip.lines[1]), "string", "control " .. index .. ": a title")
		truthy(GameTooltip.lines[1] ~= "", "control " .. index .. ": a title that says something")
		eq(type(GameTooltip.lines[2]), "string", "control " .. index .. " (" .. GameTooltip.lines[1] .. "): an explanation")
		control:GetScript("OnLeave")(control)
	end
	eq(#M.luaErrors, 0, "and hovering raises nothing")
end)

test("the eight no-trigger buttons on the settings page are headed by the button's name", function()
	Load({ labelStyle = "playstation" })
	Open(ns.Options.panel)
	local titles = {}
	for _, control in ipairs(Hoverable(ns.Options.panel)) do
		control:GetScript("OnEnter")(control)
		if GameTooltip.lines[2]:find("^What this button does while no trigger is held") then
			titles[#titles + 1] = GameTooltip.lines[1]
		end
	end
	eq(table.concat(titles, ", "), "D-pad Left, D-pad Up, D-pad Right, D-pad Down, Square, Triangle, Circle, Cross", "one tooltip for each, by the name printed on the controller")
end)

test("every row of the Other buttons page has a tooltip, before and after a button was found", function()
	Load()
	local panel = ns.Options.buttonsPanel
	Open(panel)
	local function HoverAll(what)
		local seen = 0
		for index, control in ipairs(Hoverable(panel)) do
			if control:IsShown() then
				GameTooltip.lines = {}
				control:GetScript("OnEnter")(control)
				eq(type(GameTooltip.lines[1]), "string", what .. ", control " .. index .. ": a title")
				truthy(GameTooltip.lines[1] ~= "", what .. ", control " .. index .. ": a title that says something")
				eq(type(GameTooltip.lines[2]), "string", what .. ", control " .. index .. ": an explanation")
				control:GetScript("OnLeave")(control)
				seen = seen + 1
			end
		end
		return seen
	end
	eq(HoverAll("at first"), 13, "ten buttons, the one that listens, the way to combinations and the one that opens Key Bindings")
	ns.Options.caughtKey = "PADSOCIAL"
	ns.Options:Sync()
	eq(HoverAll("with a button found"), 14, "and the found button's own row")
	eq(#M.luaErrors, 0, "hovering raises nothing")
end)

---------------------------------------------------------------------------
-- Stances kept on their button, for every class that has them
---------------------------------------------------------------------------
test("a Warrior's stance buttons, put on the bar in one stance, are there in the other two", function()
	M.class = "WARRIOR"
	M.lockActionBars = false
	M.form, M.bonusbar = 1, 1 -- a Warrior is always in a stance: Battle, to begin with
	Load()
	eq(Slots(2), "265 266 267 268 269 270 271 272", "in Battle Stance the right set is Battle's own")
	-- Dropped on the bar in Battle Stance: the three stances, on three buttons of the right set.
	for index, spell in ipairs({ 2457, 71, 2458 }) do
		local button = M.frames[("FreeControlButton2_%d"):format(index)]
		M.SetCursor({ kind = "spell", spell = spell })
		button:GetScript("OnReceiveDrag")(button)
	end
	eq(M.actions[265].spell, 2457, "they went into Battle's slots: there are no others to be seen")
	M.Advance(0.01)
	M.EnterCombat()
	M.ShapeshiftTo("Defensive Stance")
	eq(Slots(2), "265 266 267 276 277 278 279 280", "in Defensive Stance the three stance buttons are still there, and the rest is Defensive's own")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PADDRIGHT")
	M.KeyUp("PADRTRIGGER")
	eq(Used(), "267", "and the key casts it: Berserker Stance, from Defensive")
	M.ShapeshiftTo("Berserker Stance")
	eq(Slots(2), "265 266 267 284 285 286 287 288", "the same in Berserker Stance")
	M.LeaveCombat()
	-- Something of Berserker's own on the first of them covers it in Berserker only.
	local first = M.frames.FreeControlButton2_1
	M.SetCursor({ kind = "spell", spell = 1680 }) -- Whirlwind
	first:GetScript("OnReceiveDrag")(first)
	eq(M.placed[#M.placed], 281, "dropped into Berserker's own slot")
	M.Advance(0.01)
	eq(Slots(2), "281 266 267 284 285 286 287 288", "Berserker has its own there now")
	M.ShapeshiftTo("Battle Stance")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "Battle is as it was")
	M.ShapeshiftTo("Defensive Stance")
	eq(Slots(2), "265 266 267 276 277 278 279 280", "and Defensive still shows all three")
	eq(#M.luaErrors, 0, "nothing refused")
end)

test("a form put on a button while in another form shows as a caster too", function()
	M.class = "DRUID"
	M.lockActionBars = false
	Load()
	M.ShapeshiftTo("Bear Form")
	local button = M.frames.FreeControlButton2_3
	M.SetCursor({ kind = "spell", spell = 768 }) -- Cat Form, dropped while a bear
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 283, "into Bear's slot for the button")
	M.Advance(0.01)
	M.ShapeshiftTo(nil)
	eq(ns.Buttons:GetSlot(2, 3), 283, "as a caster the button shows it, having nothing of its own there")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 3), 283, "and as a cat")
	M.ShapeshiftTo(nil)
	M.SetCursor({ kind = "spell", spell = 5176 }) -- Wrath, dropped as a caster
	button:GetScript("OnReceiveDrag")(button)
	eq(M.placed[#M.placed], 195, "what is dropped on it as a caster is the caster's own")
	M.Advance(0.01)
	eq(ns.Buttons:GetSlot(2, 3), 195, "and covers it there")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 3), 283, "but not as a cat")
end)

-- What a button that changes should show, from the rule alone: its own slot in the stance if
-- that holds anything, else the first of its slots (no stance first, then stance 1 to 5) that
-- holds a stance or form, else its own slot.
local function ExpectKept(own, held, stance, isForm)
	if held[own[stance]] then return own[stance] end
	for other = 0, 5 do
		local spell = held[own[other]]
		if spell and isForm[spell] then return own[other] end
	end
	return own[stance]
end

test("stances scattered over a class's buttons at random: every button shows what the rule says, in every stance", function()
	Load()
	local seed = 20261123
	local function Random(n) -- a small generator of its own, so the scenario is the same on every run
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed % n + 1
	end
	local checked = 0
	for _, variant in ipairs(VARIANTS) do
		M.class, M.forms = variant.class, variant.forms
		local forms = M.GetForms()
		local isForm = {}
		for _, form in ipairs(forms) do isForm[form[2]] = true end
		for round = 1, 6 do
			M.Shapeshift(0)
			ns.db.stanceSet, ns.db.page = "all", 1
			M.actions = {}
			ns.Refresh()
			-- What each changing button's slots are, read off the bar itself in each stance while
			-- every slot is empty (nothing is kept then).
			local own = {}
			for bar = 0, 5 do
				M.bonusbar = bar
				M.RunDrivers()
				for set = 0, 2 do
					for index = 1, set == 0 and 4 or 8 do
						local id = set * 10 + index
						own[id] = own[id] or {}
						own[id][bar] = ns.Buttons:GetSlot(set, index)
					end
				end
			end
			-- Scatter stances, forms and ordinary spells over those slots.
			local held = {}
			for _, slots in pairs(own) do
				for bar = 0, 5 do
					local roll = Random(10)
					if roll <= 2 and #forms > 0 then
						held[slots[bar]] = forms[Random(#forms)][2]
					elseif roll == 3 then
						held[slots[bar]] = 5176
					end
				end
			end
			for slot, spell in pairs(held) do M.actions[slot] = { texture = "spell " .. spell, spell = spell } end
			M.Fire("ACTIONBAR_SLOT_CHANGED", 0)
			M.Advance(0.01)
			M.EnterCombat()
			for bar = 0, 5 do
				M.bonusbar = bar
				M.RunDrivers()
				for id, slots in pairs(own) do
					local set, index = math.floor(id / 10), id % 10
					local expected = ExpectKept(slots, held, bar, isForm)
					local what = ("%s, round %d, stance bar %d, button %d/%d"):format(variant.name, round, bar, set, index)
					eq(ns.Buttons:GetSlot(set, index), expected, what)
					eq(M.frames[("FreeControlKey%d_%d"):format(set, index)]:GetAttribute("action"), expected, what .. ": the key")
					checked = checked + 1
				end
			end
			M.LeaveCombat()
		end
	end
	truthy(checked > 4000, "buttons looked at: " .. checked)
	eq(#M.luaErrors, 0, "nothing refused")
end)

---------------------------------------------------------------------------
-- A button of its own for a stance or form
---------------------------------------------------------------------------
local DRUID_SWITCHER = { "cmd:SHAPESHIFTBUTTON1", "cmd:SHAPESHIFTBUTTON3", "action", "action",
	"cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }

test("a no-trigger button can be a stance's own button: it changes to it, in a fight, on every page", function()
	M.class = "DRUID"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "cmd:SHAPESHIFTBUTTON1", "D-pad Left runs the game's own command for the first stance or form")
	eq(Binding("PADDUP"), "cmd:SHAPESHIFTBUTTON3", "D-pad Up the one for the third")
	local bear, cat = ns.Buttons.role[1], ns.Buttons.role[2]
	truthy(bear:IsShown() and cat:IsShown(), "both show on the bar, in place of action slots")
	eq(bear.fc.icon:GetTexture(), "icon 5487", "wearing Bear Form's own icon")
	eq(cat.fc.icon:GetTexture(), "icon 768", "and Cat Form's")
	eq(bear.fc.lit:GetAlpha(), 0, "not lit: the character is in no form")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(M.form, 1, "a press changes to Bear Form")
	eq(bear.fc.lit:GetAlpha(), 1, "its button is lit while the character is a bear")
	eq(cat.fc.lit:GetAlpha(), 0, "the other is not")
	eq(Slots(2), "281 282 283 284 285 286 287 288", "and the bar has followed the form")
	eq(Slots(0), "- - 107 108 - - - -", "the two D-pad buttons left as slots change with it; the stance buttons are not slots at all")
	M.Tap("PADDUP")
	eq(M.form, 3, "straight from bear to cat")
	eq(cat.fc.lit:GetAlpha(), 1, "lit")
	eq(bear.fc.lit:GetAlpha(), 0, "and the bear's is out")
	M.MouseClick(M.frames.FreeControlPageNext)
	eq(Binding("PADDLEFT"), "cmd:SHAPESHIFTBUTTON1", "on page 2 the stance buttons are the same")
	truthy(bear:IsShown(), "and on show")
	M.Tap("PADDUP")
	eq(M.form, 0, "pressed in the form it is for, a Druid's button leaves the form")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "nothing refused: the game runs its own command")
end)

test("a stance's button says what it is, and that nothing can cover it", function()
	M.class = "DRUID"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear = ns.Buttons.role[1]
	bear:GetScript("OnEnter")(bear)
	eq(GameTooltip.lines[1], "D-pad Left", "the button")
	eq(GameTooltip.lines[2], "Stance or form: Bear Form", "what it changes to")
	truthy(GameTooltip.lines[3]:find("on every page and in every stance: nothing on the bar can cover it"), "and what makes it different from a slot")
end)

test("the menu of a no-trigger button offers the character's own stances and forms, by name", function()
	local menus = UseMenus()
	M.class = "WARRIOR"
	M.form, M.bonusbar = 1, 1
	Load()
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][1], 1)
	local labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	local list = table.concat(labels, " | ")
	truthy(list:find("Bags | Stance or form: Battle Stance | Stance or form: Defensive Stance | Stance or form: Berserker Stance | Target your target's target | "), "after the commands: " .. list)
	truthy(list:find("Sit or stand | Next page | Previous page | Hold for page 2 | Hold for page 3 | Target next party member .* Loot roll: Pass | Back to the no%-trigger set$"), "and after the game's other commands, FreeControl's own jobs: " .. list)
	Pick(menus.last, "Stance or form: Defensive Stance")
	eq(ns.db.roles[1], "cmd:SHAPESHIFTBUTTON2", "picking one gives the button the game's command for it")
	eq(Binding("PADDLEFT"), "cmd:SHAPESHIFTBUTTON2", "bound")
	eq(ns.Buttons.role[1].fc.icon:GetTexture(), "icon 71", "and wearing the stance's icon")
	M.Tap("PADDLEFT")
	eq(M.form, 2, "a press changes stance")
	eq(Slots(2), "273 274 275 276 277 278 279 280", "and the right set follows")
	M.Tap("PADDLEFT")
	eq(M.form, 2, "pressed again, a Warrior stays in the stance")
	eq(ns.Buttons.role[1].fc.lit:GetAlpha(), 1, "its button lit")
end)

test("a stance's button on a character without that stance is named for what it is, and does nothing", function()
	M.class = "MAGE"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 }) -- the buttons' jobs are shared by every character
	local widget = ns.Buttons.role[1]
	eq(widget.fc.icon:GetTexture(), "Interface\\AddOns\\FreeControl\\Art\\Role-Generic", "a plain icon")
	eq(widget.fc.lit:GetAlpha(), 0, "never lit")
	widget:GetScript("OnEnter")(widget)
	eq(GameTooltip.lines[2], "Stance or form 1 (this character has none)", "the tooltip says why")
	M.Tap("PADDLEFT")
	eq(M.form, 0, "a press does nothing")
	local menus = UseMenus()
	ns.Options:OpenRoleMenu(widget, 1)
	for _, item in ipairs(menus.last.items) do
		eq(item.text:find("Stance or form"), nil, "and the menu offers no stances to a class that has none")
	end
	Open(ns.Options.panel)
	local found = false
	for _, frame in ipairs(M.all) do
		found = found or frame:GetText() == "Stance or form 1 (this character has none)"
	end
	truthy(found, "the settings page names the job the same way instead of showing the command")
end)

test("a stance that cannot be changed to right now is dark, and one the game learns of later gets its icon", function()
	M.class = "DRUID"
	M.forms = { { "Bear Form", 5487, 3 } }
	M.uncastable[1] = true
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear, cat = ns.Buttons.role[1], ns.Buttons.role[2]
	eq(bear.fc.icon.calls.SetVertexColor[1], 0.4, "Bear Form cannot be used here: dark")
	eq(cat.fc.icon:GetTexture(), "Interface\\AddOns\\FreeControl\\Art\\Role-Generic", "the third form is not learned yet: a plain icon")
	M.uncastable[1] = nil
	M.Fire("UPDATE_SHAPESHIFT_USABLE")
	eq(bear.fc.icon.calls.SetVertexColor[1], 1, "usable again: bright")
	M.forms = { { "Bear Form", 5487, 3 }, { "Aquatic Form", 1066, 0 }, { "Cat Form", 768, 1 } }
	M.Fire("UPDATE_SHAPESHIFT_FORMS")
	eq(cat.fc.icon:GetTexture(), "icon 768", "learned: the button wears the form's icon")
end)

test("the game's icon on a square button is trimmed like a spell's, and the addon's own icons are not", function()
	M.class = "DRUID"
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear = ns.Buttons.role[1]
	eq(bear.fc.icon.calls.SetTexCoord[1], 0.07, "D-pad Left is square: the form's icon is trimmed")
	SlashCmdList.FREECONTROL("off")
	SlashCmdList.FREECONTROL("on")
	ns.db.roles[1] = "cmd:TARGETNEARESTENEMY"
	ns.RequestRefresh()
	eq(bear.fc.icon.calls.SetTexCoord[1], 0, "one of the addon's own icons is shown whole again")
	ns.db.roles[6] = "cmd:SHAPESHIFTBUTTON3"
	ns.RequestRefresh()
	eq(ns.Buttons.role[6].fc.icon.calls.SetTexCoord[1], 0, "a round button's icon is cut to shape by its mask, not trimmed")
end)

test("on a client that seals what it says about stances in a fight, the buttons keep their pictures and nothing fails", function()
	M.class = "DRUID"
	M.sealForms = true
	Load({ roles = DRUID_SWITCHER, mouseStep = 2 })
	local bear = ns.Buttons.role[1]
	eq(bear.fc.icon:GetTexture(), "icon 5487", "outside a fight everything is known")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(M.form, 1, "the button still changes stance")
	eq(bear.fc.icon:GetTexture(), "icon 5487", "and keeps its icon")
	eq(bear.fc.lit:GetAlpha(), 0, "what is not known is not shown: no light")
	bear:GetScript("OnEnter")(bear)
	eq(GameTooltip.lines[2], "Stance or form: Stance or form 1", "the tooltip falls back on the number")
	M.LeaveCombat()
	M.Fire("UPDATE_SHAPESHIFT_FORM")
	eq(bear.fc.lit:GetAlpha(), 1, "after the fight the light is right again")
	eq(#M.luaErrors, 0, "no sealed value was read")
end)

test("a bumper or a paddle can be given a stance from the Other buttons page", function()
	local menus = UseMenus()
	M.class = "DRUID"
	Load()
	local rows = ButtonRows()
	rows["Paddle 1"]:GetScript("OnClick")(rows["Paddle 1"])
	Pick(menus.last, "Stance or form: Cat Form")
	eq(M.userBindings.PADPADDLE1, "SHAPESHIFTBUTTON3", "the game's own command, as a key binding of the player's")
	eq(rows["Paddle 1"]:GetText(), "Stance or form: Cat Form", "named on the row")
	M.EnterCombat()
	M.Tap("PADPADDLE1")
	eq(M.form, 3, "the paddle changes form, in a fight")
	M.LeaveCombat()
	M.class, M.forms = "MAGE", nil
	ns.Options:Sync()
	eq(rows["Paddle 1"]:GetText(), "Stance or form 3 (this character has none)", "on a character without it, the row still says what the binding is")
end)

---------------------------------------------------------------------------
-- The pictures, and where the pager is
---------------------------------------------------------------------------
test("every picture the addon asks for is a file in its Art folder", function()
	M.class = "DRUID"
	Load({ roles = { "cmd:TARGETNEARESTENEMY", "cmd:TARGETNEARESTFRIEND", "cmd:STARTATTACK", "cmd:TOGGLEAUTORUN",
		"cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }, mouseStep = 2 })
	-- Bring everything on show at least once: both label styles, a held button, a proc, the pages.
	for _, style in ipairs({ "xbox", "playstation", "nintendo" }) do
		SlashCmdList.FREECONTROL("off")
		ns.db.labelStyle = style
		SlashCmdList.FREECONTROL("on")
	end
	ns.db.roles = { "cmd:TOGGLEWORLDMAP", "cmd:OPENALLBAGS", "cmd:SOMETHINGTYPEDBYHAND", "pass", "action", "action", "action", "action" }
	ns.RequestRefresh()
	for _, name in ipairs({ "Next", "Prev" }) do
		local arrow = M.frames["FreeControlPage" .. name]
		arrow:GetScript("OnMouseDown")(arrow)
		arrow:GetScript("OnMouseUp")(arrow)
	end
	local prefix = "Interface\\AddOns\\FreeControl\\Art\\"
	local count = 0
	for texture in pairs(M.textures) do
		if texture:sub(1, #prefix) == prefix then
			local file = "FreeControl/Art/" .. texture:sub(#prefix + 1) .. ".tga"
			truthy(FileExists(file), "the file for " .. texture .. " (" .. file .. ")")
			count = count + 1
		end
	end
	truthy(count >= 40, "pictures asked for: " .. count)
end)

test("the pager hangs under the both-triggers set, and nothing of it is in the middle of the bar", function()
	Load()
	local root = M.frames.FreeControlBar
	local function Place(frame)
		local point = frame.__calls.SetPoint
		eq(point[1], "CENTER", "by its middle")
		eq(point[2], root, "on the bar")
		return point[4], point[5]
	end
	local x, y = Place(ns.Bars.pager)
	eq(x, 0, "centred under the bottom set")
	-- The bottom set's middle is 54 below the bar's; its labels reach 38.5 below that, 1.2 times
	-- as far while the set is held.
	truthy(y < -54 - 38.5 * 1.2 - 8, "its top is below the set and its labels at their held size: " .. y)
	truthy(y > -118, "and it is still on the bar: " .. y)
	local nextX, nextY = Place(M.frames.FreeControlPageNext)
	local prevX, prevY = Place(M.frames.FreeControlPagePrev)
	eq(nextY, y, "the arrow up is level with it")
	eq(prevY, y, "and the arrow down")
	truthy(prevX < 0 and nextX > 0 and prevX == -nextX, "one at each end of the plate: previous on the left, next on the right")
	truthy(ns.Bars.pager.__calls.SetSize[2] <= 16, "smaller than half a button")
	eq(ns.Bars.pager.plate:GetTexture(), "Interface\\AddOns\\FreeControl\\Art\\Page-Plate", "the number sits on a plate, not on nothing")
	eq(M.frames.FreeControlPageNext.fc.arrow:GetTexture(), "Interface\\AddOns\\FreeControl\\Art\\Page-Next", "an arrowhead on each end")
	-- A larger held set pushes the pager further down, so the two never overlap.
	SlashCmdList.FREECONTROL("off")
	ns.db.activeScale = 1.5
	SlashCmdList.FREECONTROL("on")
	local _, lower = Place(ns.Bars.pager)
	truthy(lower < y, "with a larger held set the pager sits lower: " .. lower)
	truthy(lower < -54 - 38.5 * 1.5 - 8, "clear of the labels at that size")
	local _, arrowY = Place(M.frames.FreeControlPageNext)
	eq(arrowY, lower, "arrows and all")
end)

test("an arrow of the pager darkens while the mouse holds it", function()
	Load()
	local next = M.frames.FreeControlPageNext
	next:GetScript("OnMouseDown")(next)
	eq(next.fc.arrow:GetTexture(), "Interface\\AddOns\\FreeControl\\Art\\Page-Next-Pushed", "held")
	next:GetScript("OnMouseUp")(next)
	eq(next.fc.arrow:GetTexture(), "Interface\\AddOns\\FreeControl\\Art\\Page-Next", "let go")
	local prev = M.frames.FreeControlPagePrev
	prev:GetScript("OnMouseDown")(prev)
	eq(prev.fc.arrow:GetTexture(), "Interface\\AddOns\\FreeControl\\Art\\Page-Prev-Pushed", "the other arrow has its own pictures")
end)

test("the names on the settings page follow the controller style while the page is open", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local function Has(name)
		for _, text in ipairs(panel.__texts) do
			if text:GetText() == name then return true end
		end
		return false
	end
	truthy(Has("X") and Has("D-pad Left"), "Xbox names to begin with")
	eq(Has("Square"), false, "no PlayStation ones")
	SlashCmdList.FREECONTROL("off")
	ns.db.labelStyle = "playstation"
	SlashCmdList.FREECONTROL("on")
	truthy(Has("Square") and Has("Triangle"), "changed to PlayStation: the rows are renamed")
	eq(Has("X"), false, "and the old names are gone")
end)

test("a kept stance shows on the stance page only: the other pages are untouched", function()
	M.class = "DRUID"
	Load()
	M.actions[193] = { texture = "cat", spell = 768 }
	M.Fire("ACTIONBAR_SLOT_CHANGED", 193)
	M.Advance(0.01)
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 193, "page 1 in Cat: kept")
	M.MouseClick(M.frames.FreeControlPageNext)
	ShowsPage(2, "page 2 in Cat is page 2, with nothing kept on it")
	M.ShapeshiftTo(nil)
	ShowsPage(2, "and as a caster")
end)

test("where the Gamepad options put the stance bar on page 2, it is page 2's buttons that keep a stance", function()
	M.class = "DRUID"
	M.cvars.GamepadStanceBarOverride = "7" -- page 2, right bar
	Load()
	M.actions[221] = { texture = "cat", spell = 768 }  -- page 2, right set, first button
	M.actions[193] = { texture = "bear", spell = 5487 } -- the same button on page 1, which no form changes
	M.Fire("ACTIONBAR_SLOT_CHANGED", 221)
	M.Advance(0.01)
	local header = M.frames.FreeControlHeader
	eq(header:GetAttribute("fc-keep-1-2-1"), 221, "the stance on page 2 is the one kept")
	M.ShapeshiftTo("Cat Form")
	eq(ns.Buttons:GetSlot(2, 1), 193, "page 1 does not change with the form at all")
	M.MouseClick(M.frames.FreeControlPageNext)
	eq(Slots(2), "221 266 267 268 269 270 271 272", "page 2 does, and keeps its stance button")
end)

---------------------------------------------------------------------------
-- Pages and the page selector as settings
---------------------------------------------------------------------------
-- The tick box on a settings page with this label.
local function TickBox(panel, label)
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Text and frame.Text:GetText() == label then return frame end
	end
	error("no tick box called " .. label, 2)
end

local function Tick(box, on)
	box:SetChecked(on)
	box:GetScript("OnClick")(box)
end

test("with pages switched off the bar stays on the page picked in the settings, and nothing turns it", function()
	M.userBindings = { PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton", PADLSHOULDER = "CLICK FreeControlPagePrev:LeftButton" }
	Load({ pages = false, page = 2 })
	eq(ns.Layout.GetPageCount(), 1, "nothing to turn through")
	ShowsPage(2, "the page picked")
	eq(ns.Bars.pager:IsShown(), false, "no selector")
	eq(M.frames.FreeControlPageNext:IsShown(), false, "no arrow up")
	eq(M.frames.FreeControlPagePrev:IsShown(), false, "no arrow down")
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "a button bound to an arrow does nothing")
	M.Tap("PADLSHOULDER")
	ShowsPage(2, "either way")
	eq(ns.db.page, 2, "and the page saved is untouched")
	SlashCmdList.FREECONTROL("page 3")
	ShowsPage(3, "the settings still pick the page")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Page 3 of 3 %(pages: off, page selector: shown%)"), "status says pages are off")
	SlashCmdList.FREECONTROL("pages on")
	truthy(ns.Bars.pager:IsVisible(), "switched on again, the selector is back")
	M.Tap("PADRSHOULDER")
	ShowsPage(1, "and the page turns")
	SlashCmdList.FREECONTROL("pages off")
	eq(ns.Bars.pager:IsShown(), false, "and off again from chat")
end)

test("with pages off, a stance changes the buttons of the page the bar is on, as it did before there were pages", function()
	Load({ pages = false, page = 2 })
	eq(ns.Layout.GetStancePage(), 2, "the only page the player has")
	M.ShapeshiftTo("Stealth")
	eq(Slots(2), "265 266 267 268 269 270 271 272", "the right set changes on it")
	eq(Slots(1), PAGE[2][1], "the rest is page 2")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Changes with your stance or form %(setting: auto%): RT set$"), "and with one page there is no page to name")
end)

test("the page selector can be taken off the bar, and a bound button still turns the page", function()
	M.userBindings = { PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton" }
	Load({ showPager = false })
	eq(ns.Bars.pager:IsShown(), false, "no plate, no number")
	local next = M.frames.FreeControlPageNext
	truthy(next:IsShown(), "the arrows stay where a bound button finds them")
	eq(next:GetAlpha(), 0, "but there is nothing of them to see")
	eq(M.TakesMouse(next), false, "and nothing to click")
	eq(M.TakesMouse(M.frames.FreeControlPagePrev), false, "either of them")
	M.EnterCombat()
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "the bound button turns the page, in a fight")
	M.LeaveCombat()
	SlashCmdList.FREECONTROL("pager on")
	truthy(ns.Bars.pager:IsVisible(), "switched on: the plate is back")
	eq(next:GetAlpha(), 1, "the arrows can be seen")
	truthy(M.TakesMouse(next), "and clicked")
	M.MouseClick(next)
	ShowsPage(3, "which turns the page")
	SlashCmdList.FREECONTROL("pager off")
	eq(ns.Bars.pager:IsShown(), false, "and off again from chat")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("pages: on, page selector: hidden"), "status says so")
end)

test("the settings page has a tick box for pages and one for the page selector", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local pages, selector = TickBox(panel, "Pages"), TickBox(panel, "Page selector on the bar")
	eq(pages:GetChecked(), true, "pages are on to begin with")
	eq(selector:GetChecked(), true, "and so is the selector")
	Tick(selector, false)
	eq(ns.db.showPager, false, "unticked: saved")
	eq(ns.Bars.pager:IsShown(), false, "and gone from the bar")
	Tick(pages, false)
	eq(ns.db.pages, false, "pages too")
	eq(ns.Layout.GetPageCount(), 1, "one page")
	Tick(pages, true)
	Tick(selector, true)
	truthy(ns.Bars.pager:IsVisible(), "both ticked again: as it was")
	SlashCmdList.FREECONTROL("pages off")
	eq(pages:GetChecked(), false, "and the boxes follow what is typed in chat")
end)

test("saved page and mouse settings that make no sense go back to their defaults", function()
	Load({ pages = "yes", showPager = 0, mouseMode = "no", mouseIndex = 12 })
	eq(ns.db.pages, true, "pages")
	eq(ns.db.showPager, true, "the selector")
	eq(ns.db.mouseMode, true, "mouse mode")
	eq(ns.db.mouseIndex, 6, "and the button remembered for it")
end)

---------------------------------------------------------------------------
-- Mouse mode as a setting
---------------------------------------------------------------------------
test("with mouse mode switched off its button is an ordinary slot, with an action of its own on each page", function()
	M.lockActionBars = false
	Load()
	eq(Binding("PAD4"), "click:FreeControlMouse", "to begin with Y is the mouse button")
	SlashCmdList.FREECONTROL("mouse off")
	eq(ns.db.mouseMode, false, "switched off")
	eq(ns.db.roles[6], "action", "Y is an action slot")
	eq(ns.db.mouseIndex, 6, "and it is remembered that Y was the mouse button")
	eq(Binding("PAD4"), "click:FreeControlKey0_6", "bound as one")
	eq(ns.Buttons.role[6]:IsShown(), false, "the mouse button's picture is off the bar")
	local button = M.frames.FreeControlButton0_6
	truthy(button:IsShown(), "and a slot is in its place")
	local seen, slots = {}, {}
	for page = 1, 3 do
		local slot = ns.Buttons:GetSlot(0, 6)
		eq(seen[slot], nil, "page " .. page .. " has a slot of its own for it")
		seen[slot] = true
		slots[page] = slot
		M.SetCursor({ kind = "spell", spell = 1000 + page })
		button:GetScript("OnReceiveDrag")(button)
		eq(FreeControlFaces[slot].id, 1000 + page, "page " .. page .. ": what is dropped on it goes there")
		M.MouseClick(M.frames.FreeControlPageNext)
	end
	eq(table.concat(slots, " "), "F1-6 F2-6 F3-6", "independent of every LT + RT slot")
	eq(#M.placed, 0, "no native actions were overwritten")
	for page = 1, 3 do
		eq(button.fc.icon:GetTexture(), "spell " .. (1000 + page), "page " .. page .. " shows its own action")
		M.used = {}
		M.Tap("PAD4")
		eq(M.direct[page], "spell:" .. (1000 + page), "and Y casts it")
		M.MouseClick(M.frames.FreeControlPageNext)
	end
	eq(M.PointerVisible(), false, "no pointer came out of any of that")
end)

test("switched on again, the button is the mouse button again and what was on it is kept", function()
	Load()
	SlashCmdList.FREECONTROL("mouse off")
	M.SetCursor({ kind = "spell", spell = 635 })
	local button = ns.Buttons.action[0][6]
	button:GetScript("OnReceiveDrag")(button)
	SlashCmdList.FREECONTROL("mouse on")
	eq(ns.db.mouseMode, true, "on")
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "Y is the mouse button")
	eq(Binding("PAD4"), "click:FreeControlMouse", "bound as before")
	truthy(ns.Buttons.role[6]:IsShown(), "with its picture on the bar")
	M.Tap("PAD4")
	eq(M.PointerVisible(), true, "and it brings the pointer out")
	eq(FreeControlFaces["F1-6"].id, 635, "the action that was on the slot is still in it")
end)

test("the mouse button on another button is remembered there, and one given another job since is left alone", function()
	local roles = { "action", "action", "action", "action", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TARGETNEARESTENEMY", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ mouseStep = 2, roles = roles })
	SlashCmdList.FREECONTROL("mouse off")
	eq(ns.db.roles[5], "action", "X was the mouse button: it is the slot now")
	eq(ns.db.mouseIndex, 5, "remembered")
	eq(ns.db.roles[6], "cmd:TARGETNEARESTENEMY", "Y keeps its own job")
	SlashCmdList.FREECONTROL("mouse on")
	eq(ns.db.roles[5], "cmd:FREECONTROL_TOGGLECURSOR", "and X gets the job back")
	SlashCmdList.FREECONTROL("mouse off")
	ns.db.roles[5] = "cmd:JUMP" -- the player gives X another job while mouse mode is off
	SlashCmdList.FREECONTROL("mouse on")
	eq(ns.db.roles[5], "cmd:JUMP", "which is not taken away again")
	eq(ns.Mouse:GetBarButtonName(), nil, "so no button is the mouse button")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("No button brings the mouse pointer out"), "and status says how to give one the job")
end)

-- True when a menu has an entry with this text.
local function Offers(menu, label)
	for _, item in ipairs(menu.items) do
		if item.text == label then return true end
	end
	return false
end

test("with mouse mode off nothing of FreeControl's brings the pointer out, and nothing offers to", function()
	local menus = UseMenus()
	M.userBindings = { PADPADDLE1 = "CLICK FreeControlMouse:LeftButton" } -- a paddle given the job earlier
	Load()
	SlashCmdList.FREECONTROL("mouse off")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), false, "the paddle does nothing")
	eq(M.frames.FreeControlHeader:GetAttribute("fc-mouse"), nil, "and the click buttons are not rebound for a pointer that is not there")
	eq(ns.Mouse:GetHistory().presses, 0, "it is not counted as a press of the mouse button")
	M.printed = {}
	SlashCmdList.FREECONTROL("mouse")
	eq(M.PointerVisible(), false, "/fc mouse does not bring it out either")
	truthy(Printed("Mouse mode is switched off%. /fc mouse on switches it on again"), "and says why")
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][1], 1)
	for _, item in ipairs(menus.last.items) do
		truthy(item.text ~= "Mouse pointer on / off", "a button's menu does not offer the pointer")
	end
	local rows = ButtonRows()
	rows.RB:GetScript("OnClick")(rows.RB)
	for _, item in ipairs(menus.last.items) do
		truthy(item.text ~= "Mouse pointer on / off", "nor does the Other buttons page")
	end
	eq(rows["Paddle 1"]:GetText(), "Mouse pointer on / off (mouse mode is off)", "the paddle's row says what it was given, and why it does nothing")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	eq(Printed("No button brings the mouse pointer out"), false, "status does not ask for a mouse button")
	truthy(Printed("Mouse mode is switched off: no button of FreeControl's brings the pointer out"), "it says mouse mode is off")
	local panel = ns.Options.mousePanel
	Open(panel)
	truthy(PageSays(panel, "^Mouse mode is switched off%. No button of FreeControl's brings the mouse pointer out, and the button that did is an ordinary action slot"), "and so does its page")
	SlashCmdList.FREECONTROL("mouse on")
	eq(rows["Paddle 1"]:GetText(), "Mouse pointer on / off", "switched on again, the paddle has its job back")
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][1], 1)
	truthy(Offers(menus.last, "Mouse pointer on / off"), "and a button's menu offers the pointer again")
end)

test("with mouse mode off the click buttons are still looked after, for the pointer the game brings out itself", function()
	Load()
	SlashCmdList.FREECONTROL("mouse off")
	eq(M.cvars.GamePadCursorLeftClick, "PADLSTICK", "the left click is still the stick click, not the right trigger")
	eq(M.cvars.GamePadCursorRightClick, "PADRSTICK", "and the right")
	M.GameShowsPointer() -- a window needs a pointer
	M.Advance(0.1)
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "the stick clicks click the world while it is out")
	M.GameHidesPointer()
	M.Advance(0.1)
	eq(Binding("PADLSTICK"), nil, "and are handed back when it goes")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	eq(Printed("No button brings the mouse pointer out"), false, "and status does not ask for a mouse button nobody wants")
end)

test("mouse mode has a tick box on the main page and on its own, and they are one setting", function()
	Load()
	Open(ns.Options.panel)
	Open(ns.Options.mousePanel)
	local main, own = TickBox(ns.Options.panel, "Mouse mode"), TickBox(ns.Options.mousePanel, "Mouse mode")
	eq(main:GetChecked(), true, "on to begin with")
	Tick(own, false)
	eq(ns.db.mouseMode, false, "unticked on its own page")
	eq(ns.db.roles[6], "action", "the mouse button is a slot")
	eq(main:GetChecked(), false, "and the box on the main page follows")
	Tick(main, true)
	eq(ns.db.roles[6], "cmd:FREECONTROL_TOGGLECURSOR", "ticked on the main page: the mouse button is back")
	eq(own:GetChecked(), true, "and the other box follows")
	main:GetScript("OnEnter")(main)
	truthy(GameTooltip.lines[2]:find("Untick it and that button is an ordinary action slot instead: each page has its own action"), "the tip says what unticking does")
end)

test("every control on the Mouse mode page has a tooltip", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local count = 0
	for index, control in ipairs(Hoverable(panel)) do
		GameTooltip.lines = {}
		control:GetScript("OnEnter")(control)
		eq(type(GameTooltip.lines[1]), "string", "control " .. index .. ": a title")
		truthy(GameTooltip.lines[1] ~= "", "control " .. index .. ": a title that says something")
		eq(type(GameTooltip.lines[2]), "string", "control " .. index .. ": an explanation")
		count = count + 1
	end
	eq(count, 8, "the switch, the game's own pointer, its rule for windows and Esc, the two clicks, the two ends of the speed and the wheel")
end)

test("a setup saved with mouse mode off has no mouse button, is told nothing about one, and keeps what it had", function()
	Load({ mouseMode = false })
	eq(ns.db.roles[6], "action", "a new setup: Y is a slot from the start")
	eq(Binding("PAD4"), "click:FreeControlKey0_6", "bound as one")
	eq(Printed("mouse pointer"), false, "and the first login says nothing about a pointer")
end)

test("a setup from before 1.3 with mouse mode off is not given a mouse button", function()
	local roles = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "pass", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }
	Load({ mouseMode = false, introShown = true, roles = roles })
	eq(ns.db.roles[6], "pass", "Y keeps what it had")
	eq(Printed("New:"), false, "and nothing is announced")
	eq(ns.db.mouseStep, 2, "the step is not left for a later login to take")
end)

test("a held page is immediate, never saved, and gives way to the page the player was on", function()
	local menus = UseMenus()
	Load({ page = 3, showPager = false })
	local rows = ButtonRows()
	for page, name in ipairs({ "LB", "RB" }) do
		rows[name]:GetScript("OnClick")(rows[name])
		Pick(menus.last, "FreeControl: hold for page " .. (page + 1))
	end
	eq(M.cvars.GamePadEmulateCtrl, "none", "LB must report both down and up")
	ns.Options.Bind("PADPADDLE1", ns.Bindings.PAGE_COMMANDS.prev)
	M.EnterCombat()
	M.KeyDown("PADLSHOULDER")
	eq(ns.Layout.GetPage(), 2)
	eq(ns.db.page, 3, "a reload while holding comes back on the page the player was on")
	eq(ns.Layout.GetHomePage(), 3)
	eq(KeySlots(2), PAGE[2][2])
	M.KeyDown("PADRTRIGGER")
	M.Tap("PAD4")
	M.KeyDown("PADRSHOULDER")
	M.Tap("PAD4")
	M.KeyUp("PADLSHOULDER")
	eq(PageNumber(), 3, "releasing the older hold leaves the newer one up")
	M.Tap("PADPADDLE1")
	eq(PageNumber(), 3, "a turn cannot override a hold")
	M.KeyDown("PADLSHOULDER")
	eq(PageNumber(), 2, "the last press wins")
	M.Tap("PAD4")
	M.KeyUp("PADRSHOULDER")
	eq(PageNumber(), 2, "and stays up when the other is let go")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "both released: the page the player was on, not page 1")
	M.Tap("PAD4")
	eq(Used(), "226,254,226,254", "right trigger stays active across pages 2, 3, 2 and 3 again")
	eq(ns.db.page, 3, "and that is still the page that is saved")
	M.KeyUp("PADRTRIGGER")
	M.KeyDown("PADRSHOULDER")
	M.KeyDown("PADLSHOULDER")
	M.KeyUp("PADLSHOULDER")
	eq(PageNumber(), 3, "the older hold is restored")
	M.KeyUp("PADRSHOULDER")
	ShowsPage(3, "both released")
	M.LeaveCombat()
end)

test("two pages to live on and one to reach for from both: hold for page 2 comes back to page 3 from page 3 and to page 1 from page 1", function()
	-- The author, about to play two talent specs: "2 is the neutral page ... But if im on page
	-- 3, hold for page 2 should return to page 3, not page 1, this way, for arcane my arcane
	-- main combat spells live in page 3, and thats my natural home, if im in frost, i live in
	-- page 1 as home, either can use page 2 as a middle place".
	Load()
	ns.Options.Bind("PADLSHOULDER", ns.Bindings.PAGE_COMMANDS.hold2)
	ns.Options.Bind("PADRSHOULDER", ns.Bindings.PAGE_COMMANDS.hold3)
	ns.Options.Bind("PADPADDLE1", ns.Bindings.PAGE_COMMANDS.prev)
	ns.Options.Bind("PADPADDLE2", ns.Bindings.PAGE_COMMANDS.next)
	M.EnterCombat()
	M.KeyDown("PADRTRIGGER")
	-- At home on page 1.
	M.KeyDown("PADLSHOULDER")
	eq(PageNumber(), 2)
	M.Tap("PAD4")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(1, "from page 1 and back")
	M.Tap("PAD4")
	-- To page 3, to stay: one press of the previous page, in the middle of a fight.
	M.Tap("PADPADDLE1")
	ShowsPage(3, "turned to page 3")
	eq(ns.db.page, 3, "which is the page to stay on now")
	M.KeyDown("PADLSHOULDER")
	eq(PageNumber(), 2)
	eq(KeySlots(2), PAGE[2][2], "page 2's buttons under the keys")
	eq(ns.db.page, 3, "a page held is not a page to stay on")
	M.Tap("PAD4")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "from page 3 and back to page 3")
	eq(KeySlots(2), PAGE[3][2])
	M.Tap("PAD4")
	eq(Used(), "226,198,226,254", "page 2, home on 1, page 2 again, home on 3")
	-- Again and again: it does not wander.
	for _ = 1, 3 do
		M.KeyDown("PADLSHOULDER")
		M.KeyUp("PADLSHOULDER")
		eq(PageNumber(), 3)
	end
	-- The other hold button is on the page the player is on already: nothing to see, and the
	-- release stays there.
	M.KeyDown("PADRSHOULDER")
	eq(PageNumber(), 3)
	M.KeyUp("PADRSHOULDER")
	ShowsPage(3, "hold for page 3 on page 3")
	-- Back to page 1 to stay, and page 2 is reached from there as before.
	M.Tap("PADPADDLE2")
	ShowsPage(1, "turned on to page 1")
	M.KeyDown("PADLSHOULDER")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(1, "from page 1 and back")
	M.KeyDown("PADRSHOULDER")
	eq(PageNumber(), 3)
	M.KeyUp("PADRSHOULDER")
	ShowsPage(1, "page 3 held from page 1 gives way to page 1")
	-- On page 2 to stay: a hold for page 3 comes back to page 2.
	M.Tap("PADPADDLE2")
	ShowsPage(2, "turned to page 2")
	M.KeyDown("PADRSHOULDER")
	eq(PageNumber(), 3)
	M.KeyDown("PADLSHOULDER")
	eq(PageNumber(), 2)
	M.KeyUp("PADLSHOULDER")
	eq(PageNumber(), 3)
	M.KeyUp("PADRSHOULDER")
	ShowsPage(2, "both let go: page 2, where the player was")
	eq(ns.db.page, 2)
	M.KeyUp("PADRTRIGGER")
	M.LeaveCombat()
end)

test("settings changed while a hold button is down leave the bar on the page the player was on, not on page 1", function()
	-- Settings handed over end every hold (a changed binding may never send its release). Up to
	-- 1.10.8 the page of a hold had put page 1 in the settings by then, whatever page the player
	-- had been on.
	Load({ page = 3 })
	ns.Options.Bind("PADLSHOULDER", ns.Bindings.PAGE_COMMANDS.hold2)
	M.KeyDown("PADLSHOULDER")
	eq(PageNumber(), 2)
	eq(FreeControlDB.page, 3, "a reload with the button down comes back on page 3: nothing of a held page is saved")
	SlashCmdList.FREECONTROL("pager off")
	ShowsPage(3, "back on the page the player was on")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "and the release that comes late changes nothing")
	eq(ns.db.page, 3)
	-- A page picked in the settings with the button down is the page, at once.
	M.KeyDown("PADLSHOULDER")
	eq(PageNumber(), 2)
	SlashCmdList.FREECONTROL("page 1")
	ShowsPage(1, "the page just picked")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(1, "and the late release leaves it")
	eq(ns.db.page, 1)
	-- /fc status says where a hold comes back to.
	SlashCmdList.FREECONTROL("page 3")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("A held page gives way to page 3 again, the page you are on to stay%."), "status says so")
	M.KeyDown("PADLSHOULDER")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "from page 3 and back")
end)

test("the words for the page hold buttons say where a release goes", function()
	Load()
	local source = ReadFile("FreeControl/Options.lua") .. ReadFile("FreeControl/Buttons.lua")
	truthy(source:find("Hold for page 2 and Hold for page 3 show their page while held and go back to the page you were on when released.", 1, true), "the Pages setting's tip")
	truthy(source:find("Hold to show this page. Let go to return to the page you were on.", 1, true), "the tip on a button with the job")
	eq(source:find("return to page 1", 1, true), nil, "and nothing says page 1 any more")
end)

test("a page hold is harmless without paging and a stale release cannot change a new selection", function()
	Load({ page = 2, pages = false })
	local key = "PADRSHOULDER"
	ns.Options.Bind(key, ns.Bindings.PAGE_COMMANDS.hold3)
	M.Tap(key)
	eq(PageNumber(), 2, "single selected page")
	SlashCmdList.FREECONTROL("pages on")
	M.KeyDown(key)
	eq(PageNumber(), 3)
	SlashCmdList.FREECONTROL("off")
	SlashCmdList.FREECONTROL("on")
	SlashCmdList.FREECONTROL("page 2")
	M.KeyUp(key)
	eq(PageNumber(), 2)
	SlashCmdList.FREECONTROL("slots bars")
	M.Tap(key)
	eq(PageNumber(), 1)
	eq(ns.db.page, 2, "regular bars did not overwrite the controller page")
end)

test("a page hold on a trigger set and a combination keys back to the current stance", function()
	Load({ stanceSet = "rt", layerRoles = { [1] = { [5] = "cmd:FREECONTROL_HOLDPAGE2" } } })
	ns.Options.Bind("CTRL-PADDUP", ns.Bindings.PAGE_COMMANDS.hold3)
	M.EnterCombat()
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PAD3")
	M.KeyUp("PADLTRIGGER")
	eq(PageNumber(), 2)
	M.KeyDown("PADLSHOULDER")
	M.KeyDown("PADDUP")
	eq(PageNumber(), 3)
	M.KeyUp("PADLSHOULDER")
	M.KeyUp("PADDUP")
	eq(PageNumber(), 2)
	M.bonusbar = 1
	M.RunDrivers()
	M.KeyUp("PAD3")
	eq(PageNumber(), 1)
	eq(ns.Buttons:GetSlot(2, 1), 265, "current stance, not the last page's slot")
end)

test("Y keeps a spell, item and macro independent of LT + RT and of each other while paging in combat", function()
	for _, slot in ipairs({ 206, 234, 262 }) do M.actions[slot] = { texture = "bottom", spell = slot } end
	Load({ mouseMode = false })
	local button, key = ns.Buttons.action[0][6], ns.Buttons.proxy[0][6]
	local function Drop(cursor)
		M.SetCursor(cursor)
		button:GetScript("OnReceiveDrag")(button)
	end
	Drop({ kind = "spell", id = 5, spell = 635 })
	ns.Options.Bind("PADLSHOULDER", ns.Bindings.PAGE_COMMANDS.hold2)
	ns.Options.Bind("PADRSHOULDER", ns.Bindings.PAGE_COMMANDS.hold3)
	M.KeyDown("PADLSHOULDER")
	eq(button.fc.hasAction, false, "page 2 is not prefilled with the spell from 206")
	Drop({ kind = "item", id = 118 })
	eq(PageNumber(), 2, "editing a held page does not reset it")
	eq(button.fc.icon:GetTexture(), "item 118")
	eq(button.fc.count:GetText(), 5)
	M.KeyUp("PADLSHOULDER")
	M.KeyDown("PADRSHOULDER")
	eq(button.fc.hasAction, false, "page 3 does not mirror 234")
	Drop({ kind = "macro", id = 7 })
	eq(key:GetAttribute("macro"), "Heal")
	M.KeyUp("PADRSHOULDER")
	M.EnterCombat()
	M.Tap("PAD4")
	M.KeyDown("PADLSHOULDER")
	eq(key:GetAttribute("spell"), nil)
	M.Fire("BAG_UPDATE_COOLDOWN")
	M.Tap("PAD4")
	M.KeyUp("PADLSHOULDER")
	M.KeyDown("PADRSHOULDER")
	eq(button:GetAttribute("item"), nil)
	M.MouseClick(button)
	M.KeyUp("PADRSHOULDER")
	eq(table.concat(M.direct, ","), "spell:635,item:item:118,macro:Heal")
	M.KeyDown("PADLTRIGGER")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PAD4")
	eq(Used(), "206", "the old bottom slot still casts normally")
	for _, slot in ipairs({ 206, 234, 262 }) do eq(M.actions[slot].spell, slot) end
	eq(#M.placed, 0)
	eq(#M.picked, 0)
end)

test("independent slots support swapping, locked dragging, combat protection and switching slot sources", function()
	FreeControlFaces = { ["F1-6"] = { kind = "item", id = 118 }, ["F2-6"] = { kind = "macrotext", id = "invalid" } }
	Load({ mouseMode = false })
	eq(FreeControlFaces["F2-6"], nil)
	local button = ns.Buttons.action[0][6]
	local take = button:GetScript("OnDragStart")
	local drop = button:GetScript("OnReceiveDrag")
	M.SetCursor({ kind = "spell", spell = 635 })
	drop(button)
	eq(M.cursor.id, 118, "displaced item goes back on the cursor")
	ClearCursor()
	M.lockActionBars = true
	take(button)
	eq(GetCursorInfo(), nil)
	M.pickupModifier = true
	M.EnterCombat()
	take(button)
	eq(GetCursorInfo(), nil)
	M.SetCursor({ kind = "macro", id = 7 })
	drop(button)
	eq(button:GetAttribute("spell"), 635)
	ClearCursor()
	M.LeaveCombat()
	SlashCmdList.FREECONTROL("slots bars")
	eq(button:GetAttribute("spell"), nil)
	M.Tap("PAD4")
	eq(Used(), "42")
	SlashCmdList.FREECONTROL("slots gamepad")
	eq(button:GetAttribute("action"), nil)
	eq(button:GetAttribute("spell"), 635)
	take(button)
	eq(M.cursor.spell, 635)
	eq(ns.Buttons.proxy[0][6]:GetAttribute("type"), nil)
	eq(button.fc.hasAction, false)
end)

test("clicking a face slot while carrying a spell places it instead of casting the old action", function()
	FreeControlFaces = { ["F1-6"] = { kind = "spell", id = 635 } }
	Load({ mouseMode = false })
	local button = ns.Buttons.action[0][6]
	M.SetCursor({ kind = "spell", spell = 853 })
	M.MouseClick(button)
	eq(M.cursor.spell, 635, "the old spell is on the cursor")
	eq(#M.direct, 0)
	ClearCursor()
	M.MouseClick(button)
	eq(M.direct[1], "spell:853")
	M.SetCursor({ kind = "unsupported" })
	M.MouseClick(button)
	eq(GetCursorInfo(), "unsupported")
	eq(button:GetAttribute("type"), "spell", "an invalid drop did not deactivate the button")
	eq(button:GetAttribute("spell"), 853)
end)

test("a face slot's own spell or item writes no label on its button, and a macro writes its name", function()
	FreeControlFaces = { ["F1-6"] = { kind = "spell", id = 635 }, ["F2-6"] = { kind = "item", id = 118 }, ["F3-6"] = { kind = "macro", id = "Heal" } }
	Load({ mouseMode = false })
	local button = ns.Buttons.action[0][6]
	eq(button.fc.icon:GetTexture(), "spell 635")
	-- The game answers a question about a spell's icon with the icon and then the spell's
	-- original icon, a number such as 135635: up to 1.10.6 that number was written on the button.
	eq(button.fc.name:GetText() or "", "", "a spell has no label")
	SlashCmdList.FREECONTROL("page 2")
	eq(button.fc.icon:GetTexture(), "item 118")
	eq(button.fc.name:GetText() or "", "", "nor has an item")
	SlashCmdList.FREECONTROL("page 3")
	eq(button.fc.name:GetText(), "Heal", "a macro is known by its name, as on the game's own bars")
	eq(#M.luaErrors, 0)
end)

test("a mount of the journal goes on a face slot and is summoned from it by the name of its spell", function()
	M.mounts[6] = { name = "Brown Horse", spell = 458 }
	M.mounts[7] = { name = "Pinto Horse", spell = 472 }
	M.mountList = { 7, 6 } -- as the journal lists them: the one wanted is not the first
	M.spellNames[458] = "Brown Horse"
	Load({ mouseMode = false })
	local button, key = ns.Buttons.action[0][6], ns.Buttons.proxy[0][6]
	local drop, take = button:GetScript("OnReceiveDrag"), button:GetScript("OnDragStart")
	M.SetCursor({ kind = "mount", id = 6 }) -- dragged out of the mount journal
	drop(button)
	eq(GetCursorInfo(), nil, "the button takes it")
	eq(#M.errors, 0)
	eq(FreeControlFaces["F1-6"].kind, "spell", "kept as the spell that summons it")
	eq(FreeControlFaces["F1-6"].id, 458)
	eq(FreeControlFaces["F1-6"].mount, true, "and marked as a mount, for a day the journal cannot be asked")
	eq(button.fc.hasAction, true)
	eq(button.fc.icon:GetTexture(), "spell 458")
	eq(button.fc.name:GetText() or "", "")
	eq(key:GetAttribute("type"), "spell")
	eq(key:GetAttribute("spell"), "Brown Horse", "by name, as /cast does it: a mount of the journal is in no spell book")
	eq(button:GetAttribute("spell"), "Brown Horse")
	M.Tap("PAD4")
	M.MouseClick(button)
	eq(table.concat(M.direct, ","), "spell:Brown Horse,spell:Brown Horse", "by the key and by the mouse")
	eq(#M.placed, 0, "and no slot of the game's is used for it")

	-- Dragged off again, it is on the cursor as the journal would put it there.
	M.pickupModifier = true
	take(button)
	eq(M.cursor.kind, "mount")
	eq(M.cursor.id, 6)
	eq(FreeControlFaces["F1-6"], nil)
	eq(button.fc.hasAction, false)
	eq(key:GetAttribute("type"), nil)

	-- From a slot of the game's that holds it, such as the LT + RT button it was on up to 1.9.1.
	M.actions[206] = { texture = "mount", mount = 6 }
	M.SetCursor({ kind = "action", id = 206 })
	drop(button)
	eq(FreeControlFaces["F1-6"].id, 458)
	eq(key:GetAttribute("spell"), "Brown Horse")
	ClearCursor()
	-- An older client names a mount in a slot by its spell.
	M.pickupModifier = true
	take(button)
	ClearCursor()
	M.actions[207] = { texture = "mount", companion = 458 }
	M.SetCursor({ kind = "action", id = 207 })
	drop(button)
	eq(FreeControlFaces["F1-6"].id, 458)
	eq(FreeControlFaces["F1-6"].mount, true)
	eq(key:GetAttribute("spell"), "Brown Horse")
	ClearCursor()

	-- A spell dropped on it takes its place, and the mount comes away on the cursor.
	M.SetCursor({ kind = "spell", spell = 635 })
	drop(button)
	eq(key:GetAttribute("spell"), 635, "an ordinary spell is still cast by its number")
	eq(M.cursor.kind, "mount")
	eq(M.cursor.id, 6)
	ClearCursor()
	eq(#M.luaErrors, 0)
end)

test("the journal's random favorite mount goes on a face slot too, and what is no mount the game knows is refused in plain words", function()
	M.spellNames[150544] = "Summon Random Favorite Mount"
	Load({ mouseMode = false })
	local button, key = ns.Buttons.action[0][6], ns.Buttons.proxy[0][6]
	local drop, take = button:GetScript("OnReceiveDrag"), button:GetScript("OnDragStart")
	C_MountJournal.Pickup(0) -- the journal's own button for it
	drop(button)
	eq(GetCursorInfo(), nil)
	eq(FreeControlFaces["F1-6"].id, 150544, "the spell behind that button")
	eq(key:GetAttribute("spell"), "Summon Random Favorite Mount")
	M.Tap("PAD4")
	eq(M.direct[1], "spell:Summon Random Favorite Mount")
	M.pickupModifier = true
	take(button)
	eq(M.cursor.kind, "mount")
	eq(M.cursor.id, 268435455, "picked up again as the journal's button")
	ClearCursor()
	eq(FreeControlFaces["F1-6"], nil)

	M.SetCursor({ kind = "mount", id = 999 }) -- a mount the game says nothing of
	drop(button)
	eq(GetCursorInfo(), "mount", "it stays on the cursor")
	eq(FreeControlFaces["F1-6"], nil)
	eq(M.errors[#M.errors], "Drop a spell, item, macro or mount here.")
	ClearCursor()
	M.SetCursor({ kind = "battlepet", id = "BattlePet-0-1" })
	drop(button)
	eq(M.errors[#M.errors], "Drop a spell, item, macro or mount here.")
	eq(FreeControlFaces["F1-6"], nil)
	eq(#M.luaErrors, 0)
end)

test("a mount's spell saved on a face slot by an earlier version, or put there from a spell book, is summoned by name too", function()
	M.mounts[6] = { name = "Brown Horse", spell = 458 }
	M.spellNames[458] = "Brown Horse"
	M.spellNames[470] = "Black Stallion"
	M.spellNames[150544] = "Summon Random Favorite Mount"
	FreeControlFaces = {
		["F1-6"] = { kind = "spell", id = 458 },             -- the journal knows it for a mount's
		["F1-7"] = { kind = "spell", id = 150544 },          -- the journal's random favorite, which is no mount of its list
		["F2-6"] = { kind = "spell", id = 635 },
		["F3-6"] = { kind = "spell", id = 470, mount = true }, -- marked when it was dropped; the journal says nothing of it today
	}
	Load({ mouseMode = false, roles = { [7] = "action" } })
	local key = ns.Buttons.proxy[0][6]
	eq(key:GetAttribute("spell"), "Brown Horse")
	eq(ns.Buttons.proxy[0][7]:GetAttribute("spell"), "Summon Random Favorite Mount")
	SlashCmdList.FREECONTROL("page 2")
	eq(key:GetAttribute("spell"), 635, "and a spell that summons no mount by its number, as before")
	SlashCmdList.FREECONTROL("page 3")
	eq(key:GetAttribute("spell"), "Black Stallion")
	eq(#M.luaErrors, 0)
end)

test("a new rank upgrades a hidden page's face action without touching a game slot", function()
	FreeControlFaces = { ["F3-6"] = { kind = "spell", id = 635 } }
	M.book = { { name = "Holy Light", spell = 635 } }
	Load({ mouseMode = false })
	M.Advance(0.1)
	M.book[1].low = true
	M.book[2] = { name = "Holy Light", spell = 639 }
	M.Fire("SPELLS_CHANGED")
	M.Advance(0.1)
	M.MouseClick(M.frames.FreeControlPagePrev)
	eq(ns.Buttons.proxy[0][6]:GetAttribute("spell"), 639)
	eq(#M.placed, 0)
end)

test("the Mouse mode page follows what is typed in chat while it is the only page open", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local box = TickBox(panel, "Mouse mode")
	eq(box:GetChecked(), true, "on to begin with")
	truthy(PageSays(panel, "^Y brings the mouse pointer out and puts it away; jumping puts it away too%. FreeControl binds it"), "and the page names the button")
	SlashCmdList.FREECONTROL("mouse off")
	eq(box:GetChecked(), false, "the box follows")
	truthy(PageSays(panel, "^Mouse mode is switched off"), "and so do the words")
	SlashCmdList.FREECONTROL("mouse on")
	eq(box:GetChecked(), true, "both ways")
	truthy(PageSays(panel, "^Y brings the mouse pointer out"), "words and all")
end)

test("on a client without a stick pointer the Mouse mode page and a button given the job say so", function()
	M.userBindings = { PADPADDLE1 = "CLICK FreeControlMouse:LeftButton" }
	SetGamePadCursorControl = nil
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	truthy(PageSays(panel, "^This client has no controller mouse pointer, so there is no mouse mode here%.$"), "the page")
	local rows = ButtonRows()
	eq(rows["Paddle 1"]:GetText(), "Mouse pointer on / off (this client has no pointer)", "and the paddle's row")
	M.Tap("PADPADDLE1")
	eq(#M.pointerCalls, 0, "which asks the game for nothing")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "and the game's rule for a pointer is not FreeControl's to change here")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, nil, "so nothing is kept of it")
end)

test("mouse mode switched off in a fight goes on working until the fight ends", function()
	Load()
	M.EnterCombat()
	M.printed = {}
	SlashCmdList.FREECONTROL("mouse off")
	truthy(Printed("In combat; the change is applied when the fight ends"), "said")
	eq(Binding("PAD4"), "click:FreeControlMouse", "Y is still bound as the mouse button: nothing can be rebound in a fight")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), true, "and both halves of a press of it still act: the pointer comes out")
	eq(Binding("PADLSTICK"), "cmd:CAMERAORSELECTORMOVE", "with the click buttons bound for it")
	eq(ns.Mouse:GetHistory().presses, 1, "counted as a press")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), false, "a second press puts it away")
	eq(Binding("PADLSTICK"), nil, "and hands the click buttons back")
	M.LeaveCombat()
	eq(Binding("PAD4"), "click:FreeControlKey0_6", "when the fight ends Y is a slot")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), false, "and brings no pointer out")
end)

test("mouse mode switched on in a fight starts when the fight ends", function()
	M.userBindings = { PADPADDLE1 = "CLICK FreeControlMouse:LeftButton" }
	Load({ mouseMode = false })
	M.EnterCombat()
	SlashCmdList.FREECONTROL("mouse on")
	M.Tap("PADPADDLE1")
	M.Advance(0.02)
	eq(M.PointerVisible(), false, "a button bound to it does nothing yet")
	eq(ns.Mouse:GetHistory().presses, 0, "neither half of the press acted")
	eq(Binding("PADLSTICK"), nil, "so the click buttons were not rebound for a pointer that did not come")
	eq(Binding("PAD4"), "click:FreeControlKey0_6", "and Y is still a slot")
	M.LeaveCombat()
	eq(Binding("PAD4"), "click:FreeControlMouse", "when the fight ends Y is the mouse button")
	M.Tap("PADPADDLE1")
	M.Advance(0.02)
	eq(M.PointerVisible(), true, "and the paddle brings the pointer out")
end)

test("a button the player bound to the mouse button goes by the mouse mode setting while FreeControl itself is switched off", function()
	M.userBindings = { PADPADDLE1 = "CLICK FreeControlMouse:LeftButton" }
	Load()
	SlashCmdList.FREECONTROL("off")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), true, "FreeControl off, mouse mode on: the binding is the player's own, and still works")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), false, "both ways")
	SlashCmdList.FREECONTROL("mouse off")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), false, "mouse mode off: it does nothing")
	SlashCmdList.FREECONTROL("mouse on")
	M.Tap("PADPADDLE1")
	eq(M.PointerVisible(), true, "and on again it works again")
end)

test("with mouse mode off, the first pointer the game brings out is explained without a mouse button", function()
	Load({ mouseMode = false })
	M.GameShowsPointer() -- a window needs a pointer
	M.Advance(0.02)
	truthy(Printed("Mouse pointer out%. The right stick moves it; Left stick click is the left click and Right stick click is the right click%. Jumping puts it away%.$"), "the clicks, and the way to put it away")
	eq(Printed("again to put it away"), false, "no button is named for that: there is none")
	eq(ns.db.mouseHintShown, true, "said once, like the other wording")
end)

test("news of the mouse button is not told while mouse mode is switched off", function()
	Load(OldSetup({ enabled = false })) -- given the button at a login with FreeControl switched off, so not told yet
	eq(ns.db.mouseNews, "pass", "the news is waiting")
	SlashCmdList.FREECONTROL("mouse off")
	eq(ns.db.roles[6], "action", "Y is a slot")
	ns.db.enabled = true
	M.printed = {}
	M.Fire("ADDON_LOADED", "FreeControl")
	M.Fire("PLAYER_LOGIN")
	eq(Printed("New:"), false, "and the next login does not call it the mouse button")
end)

test("with the regular action bars as the slots, the page settings say they change nothing and the mouse mode tip leaves the pages out", function()
	Load({ slotSource = "bars" })
	local panel = ns.Options.panel
	Open(panel)
	local function Tip(control)
		GameTooltip.lines = {}
		control:GetScript("OnEnter")(control)
		return GameTooltip.lines[2]
	end
	local nothing = "With the regular action bars as the slots there is one page, so this changes nothing%.$"
	truthy(Tip(TickBox(panel, "Pages")):find(nothing), "the Pages box says so")
	truthy(Tip(TickBox(panel, "Page selector on the bar")):find(nothing), "and the selector's")
	local mouse = Tip(TickBox(panel, "Mouse mode"))
	truthy(mouse:find("Untick it and that button is an ordinary action slot instead: it holds whatever you drop on it%.$"), "the mouse button there is a plain slot")
	eq(mouse:find("LT %+ RT"), nil, "that borrows from nowhere")
	SlashCmdList.FREECONTROL("slots gamepad")
	eq(Tip(TickBox(panel, "Pages")):find("changes nothing"), nil, "on the controller's slots the page settings say no such thing")
	truthy(Tip(TickBox(panel, "Mouse mode")):find("separately for each character"), "and the mouse mode tip says where the slot keeps its action")
	SlashCmdList.FREECONTROL("slots bars")
	SlashCmdList.FREECONTROL("mouse off")
	eq(ns.Buttons:GetSlot(0, 6), 42, "the slot itself is the sixth of the Bottom Left bar's own")
end)

---------------------------------------------------------------------------
-- The game's own pointer, and the enemy it picks
---------------------------------------------------------------------------
test("the game can be told not to bring its pointer out by itself, and its own settings come back afterwards", function()
	Load({ windowPointer = true }) -- the player asked for the game's rule for windows: see below
	eq(M.cvars.GamePadCursorAutoEnable, "1", "to begin with the game's settings are left alone")
	eq(M.cvars.GamePadCursorForTargeting, "1", "both of them")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, nil, "untouched: nothing to put back")
	SlashCmdList.FREECONTROL("gamepointer off")
	eq(ns.db.gamePointer, false, "saved")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "the pointer no longer comes out when a window opens")
	eq(M.cvars.GamePadCursorForTargeting, "0", "nor to aim a spell at the ground")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, "1", "the player's own value is kept")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("The game is told not to bring the pointer out by itself %(GamePadCursorAutoEnable and GamePadCursorForTargeting are set to 0%)"), "status says so")
	truthy(Printed("GamePadCursorAutoEnable = 0, GamePadCursorForTargeting = 0"), "and shows both as they are now")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "FreeControl switched off: the game has its own value back")
	eq(M.cvars.GamePadCursorForTargeting, "1", "both")
	SlashCmdList.FREECONTROL("on")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "and on again it is as the player set it here")
	SlashCmdList.FREECONTROL("gamepointer on")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "switched back: the game brings its pointer out again")
	eq(M.cvars.GamePadCursorForTargeting, "1", "for spells too")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	eq(Printed("The game is told not to bring the pointer out"), false, "and status no longer says otherwise")
end)

test("a player who switched the game's pointer off themselves keeps it off", function()
	M.cvars.GamePadCursorAutoEnable = "0"
	Load()
	eq(M.cvars.GamePadCursorAutoEnable, "0", "FreeControl does not switch it on")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, nil, "and has nothing to put back")
	SlashCmdList.FREECONTROL("gamepointer off")
	SlashCmdList.FREECONTROL("gamepointer on")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "off and on again here, it is still as they had it")
end)

test("the Mouse mode page has a tick box for the game's own pointer, and says what is left of the pointer", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local box = TickBox(panel, "The game may bring the pointer out")
	eq(box:GetChecked(), true, "ticked to begin with")
	box:GetScript("OnEnter")(box)
	truthy(GameTooltip.lines[2]:find("console variables GamePadCursorAutoEnable and GamePadCursorForTargeting are set to 0"), "the tip names what it changes")
	Tick(box, false)
	eq(ns.db.gamePointer, false, "unticked: saved")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "and applied")
	truthy(PageSays(panel, "^Y brings the mouse pointer out and puts it away.*The game is told not to bring the pointer out by itself%. While the pointer is out"), "with mouse mode on the page says the button is the one way left")
	Tick(TickBox(panel, "Mouse mode"), false)
	truthy(PageSays(panel, "^Mouse mode is switched off%..*The game is told not to bring its own pointer out either, so the controller leaves the mouse pointer to your mouse%.$"), "with both off, nothing on the controller takes the pointer")
	Tick(box, true)
	truthy(PageSays(panel, "The game still brings its own pointer out when a window needs one, and the two buttons below are what click then%.$"), "ticked again, the game's own pointer is back")
	SlashCmdList.FREECONTROL("gamepointer off")
	eq(box:GetChecked(), false, "and the box follows what is typed in chat")
end)

-- A player's report (CurseForge, on 1.9.0): "when i once used Y or triangle to use the stick as a
-- mouse pointer, the Esc button on my keys also just activates/deactivates mouse pointer as if i
-- pressed Y and i can't access game menu via Esc anymore until i /rl". The game's own handlers
-- for the key do that wherever the game may bring the pointer out by itself (the mock has them,
-- as ToggleGameMenu). With mouse mode on FreeControl now tells the game it may not.
local function EscKey()
	M.userBindings = { ESCAPE = "TOGGLEGAMEMENU" } -- the game's own binding for the key
end

local function PressY()
	M.Tap("PAD4")
	M.Advance(0.02)
end

test("the Esc key opens the game menu after the mouse button has been used, as it did before", function()
	EscKey()
	Load()
	M.Tap("ESCAPE")
	eq(M.gameMenu, true, "before the controller is touched Esc opens the game menu")
	M.Tap("ESCAPE")
	eq(M.gameMenu, false, "and closes it")
	PressY()
	eq(ns.Mouse:IsOut(), true, "Y brings the pointer out")
	PressY()
	eq(ns.Mouse:IsOut(), false, "and puts it away")
	M.Tap("ESCAPE")
	eq(M.gameMenu, true, "Esc opens the game menu")
	eq(ns.Mouse:IsOut(), false, "and does not bring the pointer out in its place")
	M.Tap("ESCAPE")
	eq(M.gameMenu, false, "pressed again it closes the menu")
	eq(ns.Mouse:IsOut(), false, "and that is all it does")
	PressY()
	M.Tap("ESCAPE")
	eq(M.gameMenu, true, "with the pointer out Esc opens the menu too")
	eq(ns.Mouse:IsOut(), true, "and the pointer stays out, to click in it")
	M.Tap("ESCAPE")
	eq(M.gameMenu, false, "closed again")
	eq(ns.Mouse:IsOut(), true, "the pointer is still Y's to put away")
	PressY()
	eq(ns.Mouse:IsOut(), false, "which it does")
	M.target = "Hogger"
	M.Tap("ESCAPE")
	eq(M.target, nil, "with something targeted Esc drops the target first, as it always has")
	eq(M.gameMenu, false, "and opens nothing")
	eq(ns.Mouse:IsOut(), false, "nor brings the pointer out")
end)

test("the Game menu job on the bar opens the game menu after the mouse button has been used", function()
	Load()
	eq(Binding("PAD2"), "cmd:TOGGLEGAMEMENU", "B is the Game menu job")
	PressY()
	PressY()
	eq(ns.Mouse:IsOut(), false, "the pointer has been out and is away again")
	M.Tap("PAD2")
	eq(M.gameMenu, true, "B opens the game menu")
	eq(ns.Mouse:IsOut(), false, "and does not bring the pointer out in its place")
	M.Tap("PAD2")
	eq(M.gameMenu, false, "and closes it")
end)

test("with mouse mode on the game is told to leave windows and Esc alone, and gets its own setting back afterwards", function()
	Load()
	eq(ns.db.windowPointer, false, "the game's rule for windows and Esc is not asked for")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "so the game is told not to bring the pointer out for them")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, "1", "the player's own value is kept")
	eq(M.cvars.GamePadCursorForTargeting, "1", "aiming a spell at the ground is left to the game")
	eq(ns.db.cvarBackup.GamePadCursorForTargeting, nil, "untouched: nothing to put back")
	M.Tap("PADDUP") -- the controller is in use
	M.WindowOpens()
	eq(ns.Mouse:IsOut(), false, "a window that opens leaves the pointer to the mouse button")
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("With mouse mode on, the game is told not to bring the pointer out when a window opens or Esc is pressed %(GamePadCursorAutoEnable is set to 0%), so that Esc opens the game menu%."), "status says what was done and why")
	truthy(Printed("With no window open, the game says the Esc key would now: open the game menu%."), "and what the game says Esc would do")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "FreeControl switched off: the game has its own value back")
	SlashCmdList.FREECONTROL("on")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "and on again it is off again")
	M.Fire("PLAYER_LOGOUT")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "at logout the game is left as it was found")
end)

test("with mouse mode off the game's rule for windows and Esc is left as the game has it", function()
	EscKey()
	Load()
	SlashCmdList.FREECONTROL("mouse off")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "no button of FreeControl's brings the pointer out, so the game's way to it is left alone")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, nil, "and there is nothing to put back")
	M.Tap("PADDUP") -- the controller is in use
	M.Tap("ESCAPE")
	eq(ns.Mouse:IsOut(), true, "Esc brings the pointer out, which is the game's own doing")
	eq(M.gameMenu, false, "in place of the game menu")
	M.Tap("ESCAPE")
	eq(ns.Mouse:IsOut(), false, "and puts it away")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	eq(Printed("With mouse mode on"), false, "status does not speak of mouse mode's doing")
	eq(Printed("The game's own rule for windows and the Esc key is asked for"), false, "nor of a setting that is not looked at")
	truthy(Printed("With no window open, the game says the Esc key would now: bring the pointer out, and not open the game menu%."), "it does say what Esc would do")
	SlashCmdList.FREECONTROL("windowpointer on")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "the setting for mouse mode changes nothing here")
	SlashCmdList.FREECONTROL("windowpointer off")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "either way")
	SlashCmdList.FREECONTROL("gamepointer off")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "the switch for the game's own pointer still stops it")
	M.Tap("ESCAPE")
	eq(M.gameMenu, true, "and Esc opens the game menu then")
	SlashCmdList.FREECONTROL("gamepointer on")
	SlashCmdList.FREECONTROL("mouse on")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "mouse mode back on: the game is told to leave Esc alone")
end)

test("a player can have the game's rule for windows and Esc back, with what it does to Esc", function()
	EscKey()
	Load()
	SlashCmdList.FREECONTROL("windowpointer on")
	eq(ns.db.windowPointer, true, "saved")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "the game has its own setting back")
	eq(ns.db.cvarBackup.GamePadCursorAutoEnable, nil, "and nothing is kept of it")
	M.Tap("PADDUP") -- the controller is in use
	M.WindowOpens()
	eq(ns.Mouse:IsOut(), true, "a window that opens brings the pointer out")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("The game's own rule for windows and the Esc key is asked for: where it applies, a window that opens brings the pointer out, and so does Esc, which does not open the game menu then%."), "status says so")
	truthy(Printed("With no window open, the game says the Esc key would now: put the pointer away, and not open the game menu%."), "and what Esc would do with the pointer out")
	M.Tap("ESCAPE")
	eq(ns.Mouse:IsOut(), false, "Esc puts the pointer away")
	eq(M.gameMenu, false, "and does not open the game menu")
	M.Tap("ESCAPE")
	eq(ns.Mouse:IsOut(), true, "and brings it out again: what the player reported")
	eq(M.gameMenu, false, "still no game menu")
	PressY()
	eq(ns.Mouse:IsOut(), false, "the mouse button works beside it")
	SlashCmdList.FREECONTROL("windowpointer off")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "switched off again")
	M.Tap("ESCAPE")
	eq(M.gameMenu, true, "Esc opens the game menu")
	SlashCmdList.FREECONTROL("windowpointer on")
	SlashCmdList.FREECONTROL("gamepointer off")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "the switch for the game's own pointer goes before it")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	eq(Printed("The game's own rule for windows and the Esc key is asked for"), false, "and status does not claim the rule then")
end)

test("the Mouse mode page has a tick box for the game's rule for windows and Esc", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local box = TickBox(panel, "Windows and the Esc key bring the pointer out")
	eq(box:GetChecked(), false, "unticked to begin with")
	box:GetScript("OnEnter")(box)
	truthy(GameTooltip.lines[2]:find("it no longer opens the game menu, and neither does the Game menu job on the bar"), "the tip says what the rule does to Esc")
	truthy(GameTooltip.lines[2]:find("console variable GamePadCursorAutoEnable is set to 0, and your own value put back afterwards"), "and names what FreeControl changes")
	eq(PageSays(panel, "so does the Esc key"), false, "the page says nothing of the rule while it is off")
	Tick(box, true)
	eq(ns.db.windowPointer, true, "ticked: saved")
	eq(M.cvars.GamePadCursorAutoEnable, "1", "and applied")
	truthy(PageSays(panel, "^Y brings the mouse pointer out and puts it away.*A window that opens brings it out as well, and so does the Esc key, which no longer opens the game menu then%. While the pointer is out"), "the page says what else brings the pointer out now")
	Tick(TickBox(panel, "The game may bring the pointer out"), false)
	eq(PageSays(panel, "so does the Esc key"), false, "with the game's own pointer switched off the page no longer says so")
	truthy(PageSays(panel, "The game is told not to bring the pointer out by itself%."), "it says that instead")
	Tick(TickBox(panel, "The game may bring the pointer out"), true)
	SlashCmdList.FREECONTROL("windowpointer off")
	eq(box:GetChecked(), false, "and the box follows what is typed in chat")
	eq(M.cvars.GamePadCursorAutoEnable, "0", "which is applied as well")
end)

test("on a client that does not say what Esc would do, status says that", function()
	CanAutoSetGamePadCursorControl = nil
	Load()
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("With no window open, the game says the Esc key would now: this client does not say%."), "said plainly")
end)

test("the game picks only enemies in front of you when asked to, as Gamepad UI mode has it", function()
	Load()
	eq(M.cvars.SoftTargetEnemyArc, "2", "to begin with the game's own setting stands: anywhere around you")
	local panel = ns.Options.panel
	Open(panel)
	local box = TickBox(panel, "Gamepad UI enemy targeting")
	eq(box:GetChecked(), false, "not ticked unless asked for")
	box:GetScript("OnEnter")(box)
	truthy(GameTooltip.lines[2]:find("console variable SoftTargetEnemyArc 1"), "the tip names what it changes")
	truthy(GameTooltip.lines[2]:find("an addon is not allowed to"), "and what it cannot do")
	Tick(box, true)
	eq(ns.db.frontTargeting, true, "ticked: saved")
	eq(M.cvars.SoftTargetEnemyArc, "1", "in front of you")
	eq(ns.db.cvarBackup.SoftTargetEnemyArc, "2", "with the player's own value kept")
	eq(M.cvars.SoftTargetEnemy, "1", "whether the game picks enemies at all is left as it was")
	eq(M.cvars.SoftTargetForce, "1", "and so is whether it makes them your target")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("SoftTargetEnemyArc = 1 %(yours: 2%)"), "status shows both values")
	SlashCmdList.FREECONTROL("front off")
	eq(M.cvars.SoftTargetEnemyArc, "2", "switched off from chat: back to the player's own")
	eq(box:GetChecked(), false, "and the box follows")
	SlashCmdList.FREECONTROL("front on")
	eq(M.cvars.SoftTargetEnemyArc, "1", "and on from chat")
end)

test("saved settings for the game's pointer, the targeting and the buttons to hold that make no sense are dropped", function()
	Load({ gamePointer = "no", windowPointer = "yes", frontTargeting = 1, standIns = { Ctrl = "PADRSHOULDER", Alt = "padpaddle1", Shift = 5, Meta = "PADPADDLE2", Bogus = "none" } })
	eq(ns.db.gamePointer, true, "the game's pointer")
	eq(ns.db.windowPointer, false, "its rule for windows and Esc")
	eq(ns.db.frontTargeting, false, "the targeting")
	eq(ns.db.standIns.Ctrl, "PADRSHOULDER", "a button name is kept")
	eq(ns.db.standIns.Alt, nil, "one that is not in capitals is not a button name")
	eq(ns.db.standIns.Shift, nil, "nor is a number")
	eq(ns.db.standIns.Meta, nil, "and only Ctrl, Alt and Shift have a button")
	eq(ns.db.standIns.Bogus, nil, "whatever it says")
end)

---------------------------------------------------------------------------
-- Combinations: buttons that are held, and buttons pressed together
---------------------------------------------------------------------------
-- The rows of the Combinations page that are shown: [name printed on the row] = the button
-- showing its value, and the names in order.
local function ComboRows()
	local panel = ns.Options.combosPanel
	Open(panel)
	local buttons = {}
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame.Sync then buttons[#buttons + 1] = frame end
	end
	local rows, order = {}, {}
	local index = 0
	for _, label in ipairs(panel.__texts) do
		local point = label.calls.SetPoint
		local button = buttons[index + 1]
		if point and point[1] == "TOPLEFT" and point[2] == 20 and label ~= panel.__texts[1] and button and button.__calls.SetPoint[3] == point[3] + 4 then
			index = index + 1
			if button:IsShown() then
				rows[label:GetText()] = button
				order[#order + 1] = label:GetText()
			end
		end
	end
	return rows, order
end

-- Presses the button on a settings page that starts listening, then a combination: the buttons
-- in `held` are held down while `key` is tapped.
local function PressTogether(panel, held, key)
	local start
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and (frame:GetText() == "Press one..." or frame:GetText() == "Press it...") then start = frame end
	end
	start:GetScript("OnClick")(start)
	for _, button in ipairs(held) do M.KeyDown(button) end
	local result = M.Tap(key)
	for _, button in ipairs(held) do M.KeyUp(button) end
	return result
end

test("there is a Combinations page, and three ways to it", function()
	Load()
	eq(M.subcategories[3].GetID(), "Combinations", "a third page under FreeControl")
	eq(M.subcategories[3].parent, M.category, "in the game's list of addon settings")
	SlashCmdList.FREECONTROL("combos")
	eq(M.opened[#M.opened], "Combinations", "/fc combos opens it")
	M.opened = {}
	local buttons = ns.Options.buttonsPanel
	Open(buttons)
	local way
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == buttons and frame:GetText() == "Combinations..." then way = frame end
	end
	way:GetScript("OnClick")(way)
	eq(M.opened[#M.opened], "Combinations", "and so does a button on the Other buttons page")
	local main = ns.Options.panel
	Open(main)
	local other
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == main and frame:GetText() == "Other buttons..." then other = frame end
	end
	other:GetScript("OnEnter")(other)
	truthy(GameTooltip.lines[2]:find("Buttons pressed together can have a job as well: that is the Combinations page"), "which the main page points to")
	local _, order = ComboRows()
	eq(table.concat(order, ", "), "Hold as Ctrl, Hold as Alt, Hold as Shift", "the page starts with the three buttons to hold, and no combinations")
	truthy(PageSays(ns.Options.combosPanel, "^No combination has a job yet%.$"), "which it says")
end)

test("out of the box the left bumper is the button to hold, and the left trigger is not", function()
	Load()
	eq(ns.CVars:GetCombinationButton("Ctrl"), "PADLSHOULDER", "the game makes LB its Ctrl key, and FreeControl leaves that alone")
	eq(ns.CVars:GetCombinationButton("Alt"), nil, "the game has no button for Alt")
	eq(ns.CVars:GetCombinationButton("Shift"), nil, "and its Shift is the left trigger, which FreeControl needs as a trigger")
	eq(M.cvars.GamePadEmulateShift, "none", "so that one is switched off while FreeControl is active")
	local rows = ComboRows()
	eq(rows["Hold as Ctrl"]:GetText(), "LB", "the page shows the bumper")
	eq(rows["Hold as Alt"]:GetText(), "No button", "and no button for Alt")
	eq(rows["Hold as Shift"]:GetText(), "No button", "or Shift")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Held for combinations: Ctrl PADLSHOULDER, Alt none, Shift none%. Combinations with a job: none"), "status says the same")
end)

test("the menu of buttons to hold leaves out the buttons FreeControl uses itself", function()
	local menus = UseMenus()
	Load()
	local rows = ComboRows()
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	local labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	eq(table.concat(labels, " | "), "No button | LB | RB | Back | Start | Paddle 1 | Paddle 2 | Paddle 3 | Paddle 4", "the stick clicks are the two mouse clicks, so they are not offered")
	eq(Selected(menus.last), "No button", "and what is in force is marked")
	SlashCmdList.FREECONTROL("click left padpaddle1")
	SlashCmdList.FREECONTROL("click right padpaddle2")
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	eq(table.concat(labels, " | "), "No button | LB | RB | Left stick click | Right stick click | Back | Start | Paddle 3 | Paddle 4", "with the clicks moved to two paddles it is those that are left out")
end)

test("a second button to hold is picked on the page, and the game's own setting comes back when FreeControl is switched off", function()
	local menus = UseMenus()
	Load()
	local rows = ComboRows()
	M.printed = {}
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	Pick(menus.last, "RB")
	eq(ns.db.standIns.Alt, "PADRSHOULDER", "saved")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "and the game is told")
	eq(ns.db.cvarBackup.GamePadEmulateAlt, "none", "with the game's own setting kept for later")
	truthy(Printed("RB is the button to hold as Alt now: hold it and press another button, and the two together are a combination%."), "chat says what it is for")
	eq(rows["Hold as Alt"]:GetText(), "RB", "the page shows it")
	eq(M.KeyDown("PADRSHOULDER"), "modifier", "held, RB is no button press of its own")
	eq(IsAltKeyDown(), true, "it is the Alt key")
	M.KeyUp("PADRSHOULDER")
	eq(IsAltKeyDown(), false, "until it is let go")
	SlashCmdList.FREECONTROL("off")
	eq(M.cvars.GamePadEmulateAlt, "none", "FreeControl switched off: the game has no Alt button, as before")
	SlashCmdList.FREECONTROL("on")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "and on again RB is held as Alt again")
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	M.printed = {}
	Pick(menus.last, "No button")
	eq(ns.db.standIns.Alt, "none", "No button is a choice as well")
	eq(M.cvars.GamePadEmulateAlt, "none", "and RB is a plain button again")
	truthy(Printed("No button is held as Alt now%."), "said")
end)

test("a button is held as one thing at a time", function()
	Load()
	SlashCmdList.FREECONTROL("hold alt padlshoulder")
	eq(M.cvars.GamePadEmulateAlt, "PADLSHOULDER", "LB chosen as Alt is Alt")
	eq(M.cvars.GamePadEmulateCtrl, "none", "and no longer the game's Ctrl with it")
	eq(ns.CVars:GetCombinationButton("Ctrl"), nil, "no button is held as Ctrl")
	SlashCmdList.FREECONTROL("hold alt none")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "let go of as Alt, it is the game's Ctrl again")
	eq(M.cvars.GamePadEmulateAlt, "none", "and nothing is Alt")
	SlashCmdList.FREECONTROL("hold ctrl padrshoulder")
	SlashCmdList.FREECONTROL("hold shift padrshoulder")
	eq(ns.db.standIns.Ctrl, nil, "a button chosen for a second key gives up the first")
	eq(M.cvars.GamePadEmulateShift, "PADRSHOULDER", "RB is Shift")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and Ctrl is back with the game's own button")
end)

test("no button at all can be held as Ctrl, and the bumper is then a plain button", function()
	Load()
	eq(M.KeyDown("PADLSHOULDER"), "modifier", "out of the box the bumper is held, not pressed")
	M.KeyUp("PADLSHOULDER")
	M.printed = {}
	SlashCmdList.FREECONTROL("hold ctrl none")
	eq(ns.db.standIns.Ctrl, "none", "saved as no button")
	truthy(Printed("No button is held as Ctrl now%."), "and said")
	eq(Problem("was chosen to be held"), false, "which status does not take for a button that went missing")
	eq(M.cvars.GamePadEmulateCtrl, "none", "the game's own setting is switched off")
	eq(ns.db.cvarBackup.GamePadEmulateCtrl, "PADLSHOULDER", "and kept for later")
	eq(M.KeyDown("PADLSHOULDER"), "unbound", "a press of the bumper is a press now")
	M.KeyUp("PADLSHOULDER")
end)

test("a button that is held has no job of its own: choosing one takes its job away, and says so", function()
	local menus = UseMenus()
	Load()
	local jobs = ButtonRows()
	jobs.RB:GetScript("OnClick")(jobs.RB)
	Pick(menus.last, "Jump")
	eq(M.userBindings.PADRSHOULDER, "JUMP", "RB jumps")
	eq(ns.db.plainKeys.PADRSHOULDER, true, "and is a plain button")
	local saved = #M.savedBindings
	M.printed = {}
	SlashCmdList.FREECONTROL("hold alt padrshoulder")
	eq(M.userBindings.PADRSHOULDER, nil, "chosen to be held, its job is gone")
	eq(#M.savedBindings, saved + 1, "which the game is told to keep")
	eq(ns.db.plainKeys.PADRSHOULDER, nil, "and it is no plain button")
	truthy(Printed("RB no longer does this: Jump%. A button that is held for combinations has no job of its own%."), "chat says what was taken away")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "and RB is held as Alt")
	eq(jobs.RB:GetText(), "Stand in for the Alt key", "its row on the Other buttons page says what it is now")
end)

test("a button to hold that is given a job sleeps as one until the job is taken away again", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.FREECONTROL("hold alt padrshoulder")
	local jobs = ButtonRows()
	jobs.RB:GetScript("OnClick")(jobs.RB)
	M.printed = {}
	Pick(menus.last, "Bags")
	eq(M.cvars.GamePadEmulateAlt, "none", "with a job RB is a plain button")
	truthy(Printed("RB now does this: Bags%. It no longer stands in for the Alt key while FreeControl is active%."), "chat says both")
	eq(ns.CVars:GetCombinationButton("Alt"), nil, "and the Combinations page has no button for Alt")
	eq(ns.db.standIns.Alt, "PADRSHOULDER", "the choice is kept, though")
	jobs.RB:GetScript("OnClick")(jobs.RB)
	M.printed = {}
	Pick(menus.last, "Nothing")
	eq(M.cvars.GamePadEmulateAlt, "PADRSHOULDER", "without the job it is held as Alt again")
	truthy(Printed("RB has no job of its own now, and stands in for the Alt key again, as you chose on the Combinations page%."), "and chat says whose choice that was")
end)

test("a button FreeControl uses itself cannot be held, in a fight nothing changes, and status says when a chosen button is taken", function()
	Load()
	M.printed = {}
	SlashCmdList.FREECONTROL("hold ctrl padrtrigger")
	truthy(Printed("RT is one of the buttons FreeControl uses itself, so it cannot be held for combinations%."), "a trigger is refused")
	SlashCmdList.FREECONTROL("hold ctrl padlstick")
	truthy(Printed("Left stick click is one of the buttons FreeControl uses itself"), "and so is a click button")
	SlashCmdList.FREECONTROL("hold ctrl f")
	truthy(Printed("F is not a button of the controller%. They go by the game's names for them, such as PADRSHOULDER or PADPADDLE1; none is for no button%."), "and a key of the keyboard is no button to hold")
	eq(ns.db.standIns.Ctrl, nil, "nothing was saved")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and nothing changed")
	M.EnterCombat()
	M.printed = {}
	SlashCmdList.FREECONTROL("hold alt padrshoulder")
	truthy(Printed("Combination buttons cannot be changed in combat%."), "refused in a fight")
	eq(ns.db.standIns.Alt, nil, "with nothing saved")
	M.LeaveCombat()
	SlashCmdList.FREECONTROL("hold alt padrshoulder")
	eq(Problem("was chosen to be held"), false, "a button that is held is no problem")
	SlashCmdList.FREECONTROL("key rt padrshoulder")
	eq(M.cvars.GamePadEmulateAlt, "none", "made a trigger afterwards, RB is not held")
	truthy(Problem("RB was chosen to be held as Alt, but FreeControl uses that button itself or it has a job of its own, so it is not held for combinations%."), "and status says why")
end)

test("a button the player made a stand-in by hand is shown, and can be changed", function()
	local menus = UseMenus()
	M.cvars.GamePadEmulateAlt = "PADSOCIAL"
	Load()
	eq(ns.CVars:GetCombinationButton("Alt"), "PADSOCIAL", "it is the button held as Alt")
	local rows = ComboRows()
	eq(rows["Hold as Alt"]:GetText(), "PADSOCIAL", "and the page shows it, by the only name there is for it")
	rows["Hold as Alt"]:GetScript("OnClick")(rows["Hold as Alt"])
	eq(Selected(menus.last), "PADSOCIAL", "it is in the menu, marked")
	Pick(menus.last, "Paddle 4")
	eq(M.cvars.GamePadEmulateAlt, "PADPADDLE4", "another can be picked")
	eq(ns.db.cvarBackup.GamePadEmulateAlt, "PADSOCIAL", "and the player's own is kept for when FreeControl is off")
end)

test("two buttons pressed together are given a job, and in play the combination wins over the button alone", function()
	local menus = UseMenus()
	M.lockActionBars = false
	Load()
	local panel = ns.Options.combosPanel
	Open(panel)
	eq(PressTogether(panel, { "PADLSHOULDER" }, "PADDRIGHT"), "caught", "the page hears the two together")
	eq(ns.Options.caughtCombo, "CTRL-PADDRIGHT", "by the name the game gives them")
	eq(ns.Options.comboCatcher:IsShown(), false, "one combination ends the listening")
	local rows, order = ComboRows()
	eq(order[4], "LB + D-pad Right", "it has a row, named by the buttons")
	local row = rows["LB + D-pad Right"]
	eq(row:GetText(), "Nothing", "with no job yet")
	eq(PageSays(panel, "^No combination has a job yet%.$"), false, "the page no longer says there is none")
	row:GetScript("OnEnter")(row)
	eq(GameTooltip.lines[1], "LB + D-pad Right", "the tooltip is headed by the same name")
	truthy(GameTooltip.lines[2]:find("What these buttons do when they are pressed together%..*where the combination is spelled CTRL%-PADDRIGHT%."), "and says how the game spells it")
	row:GetScript("OnClick")(row)
	eq(menus.last.items[1].text, "Nothing", "the menu is the one every button has")
	M.printed = {}
	Pick(menus.last, "FreeControl: next page")
	eq(M.userBindings["CTRL-PADDRIGHT"], "CLICK FreeControlPageNext:LeftButton", "a key binding of the player's own")
	eq(M.savedBindings[#M.savedBindings], 1, "saved")
	truthy(Printed("LB %+ D%-pad Right now does this: FreeControl: next page%.$"), "chat says so")
	eq(ns.db.plainKeys["CTRL-PADDRIGHT"], nil, "a combination is not a button to keep plain")
	eq(M.cvars.GamePadEmulateCtrl, "PADLSHOULDER", "and the bumper stays a button to hold")
	eq(row:GetText(), "FreeControl: next page", "the row shows the job")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + D-pad Right", "and with a job it is still listed once")

	M.used = {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDRIGHT")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(2, "LB + D-pad Right turns the page")
	eq(Used(), "", "and does not cast what is on D-pad Right")
	M.Tap("PADDRIGHT")
	eq(Used(), "211", "D-pad Right alone casts its slot, on the page now showing")
	ShowsPage(2, "and turns nothing")
	M.EnterCombat()
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDRIGHT")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "in a fight the combination works as well")
	M.used = {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDUP")
	M.KeyUp("PADLSHOULDER")
	eq(Used(), "238", "a combination that has no job of its own is the button alone")
	M.LeaveCombat()
end)

test("three buttons together: two are held, and each combination is its own", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.FREECONTROL("hold alt padrshoulder")
	local panel = ns.Options.combosPanel
	Open(panel)
	PressTogether(panel, { "PADLSHOULDER", "PADRSHOULDER" }, "PADDLEFT")
	eq(ns.Options.caughtCombo, "ALT-CTRL-PADDLEFT", "the game spells Alt before Ctrl")
	local rows, order = ComboRows()
	eq(order[4], "LB + RB + D-pad Left", "the row names the buttons in the order they sit on the controller")
	rows[order[4]]:GetScript("OnClick")(rows[order[4]])
	Pick(menus.last, "FreeControl: previous page")
	PressTogether(panel, { "PADLSHOULDER" }, "PADDUP")
	rows, order = ComboRows()
	eq(order[4], "LB + D-pad Up", "the one just pressed comes first")
	eq(order[5], "LB + RB + D-pad Left", "and the one with a job stays listed")
	rows["LB + D-pad Up"]:GetScript("OnClick")(rows["LB + D-pad Up"])
	Pick(menus.last, "Target party member 1")
	eq(M.userBindings["CTRL-PADDUP"], "TARGETPARTYMEMBER1", "a party member is a job like any other")

	M.KeyDown("PADLSHOULDER")
	M.KeyDown("PADRSHOULDER")
	M.Tap("PADDLEFT")
	M.KeyUp("PADRSHOULDER")
	M.KeyUp("PADLSHOULDER")
	ShowsPage(3, "LB + RB + D-pad Left turns the page back, from 1 round to 3")
	M.used, M.commands = {}, {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PADDLEFT")
	eq(Used(), "237", "LB + D-pad Left is another combination, with no job: the D-pad casts")
	M.Tap("PADDUP")
	M.KeyUp("PADLSHOULDER")
	eq(M.commands[1][1] .. " " .. M.commands[1][2], "TARGETPARTYMEMBER1 down", "LB + D-pad Up targets the first of the party")
	ShowsPage(3, "and neither turned a page")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Held for combinations: Ctrl PADLSHOULDER, Alt PADRSHOULDER, Shift none%. Combinations with a job: ALT%-CTRL%-PADDLEFT = CLICK FreeControlPagePrev:LeftButton, CTRL%-PADDUP = TARGETPARTYMEMBER1"), "status lists them as the game spells them")
end)

test("the list shows every combination of controller buttons that has a job, wherever it was given", function()
	local menus = UseMenus()
	M.userBindings = {
		["CTRL-PADDDOWN"] = "TOGGLEWORLDMAP",                     -- made in the game's Key Bindings screen
		["CTRL-PAD1"] = "CLICK FreeControlMouse:LeftButton",       -- FreeControl's own, which that screen does not list
		["CTRL-F"] = "OPENALLBAGS",                                -- of the keyboard: not this page's business
		["SHIFT-PADPADDLE1"] = "CLICK SomeAddonButton:LeftButton", -- another addon's, which nothing here can find
		PADPADDLE2 = "JUMP",                                       -- one button, not a combination
	}
	Load()
	local rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + A, LB + D-pad Down", "the two that can be found, in the game's order")
	eq(rows["LB + A"]:GetText(), "Mouse pointer on / off", "with their jobs")
	eq(rows["LB + D-pad Down"]:GetText(), "World map", "both")
	rows["LB + D-pad Down"]:GetScript("OnClick")(rows["LB + D-pad Down"])
	Pick(menus.last, "Nothing")
	eq(M.userBindings["CTRL-PADDDOWN"], nil, "a job is taken away like any other")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + A", "and the combination leaves the list")
	M.userBindings["CTRL-PADDLEFT"] = "JUMP" -- the player binds one in the game's own screen while this page is open
	M.Fire("UPDATE_BINDINGS")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + A, LB + D-pad Left", "which the list picks up")
	SlashCmdList.FREECONTROL("hold ctrl padpaddle3")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "Paddle 3 + A, Paddle 3 + D-pad Left", "and the names follow the button that is held")
	SlashCmdList.FREECONTROL("hold ctrl none")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "Ctrl + A, Ctrl + D-pad Left", "with no button to hold they are named for the key")
end)

test("more combinations than the page has rows for are counted, not dropped without a word", function()
	M.userBindings = {}
	for index, key in ipairs({ "PADDUP", "PADDDOWN", "PADDLEFT", "PADDRIGHT", "PAD1", "PAD2", "PAD3", "PAD4", "PADPADDLE1", "PADPADDLE2", "PADPADDLE3", "PADPADDLE4" }) do
		M.userBindings["CTRL-" .. key] = "ACTIONBUTTON" .. index
	end
	Load()
	local _, order = ComboRows()
	eq(#order, 13, "the three buttons to hold and ten combinations")
	truthy(PageSays(ns.Options.combosPanel, "^2 more are not shown here%. The game's Key Bindings screen has them all%.$"), "and a line for the rest")
	M.userBindings["CTRL-PADPADDLE4"] = nil
	M.userBindings["CTRL-PADPADDLE3"] = nil
	M.Fire("UPDATE_BINDINGS")
	eq(PageSays(ns.Options.combosPanel, "more are not shown"), false, "which goes when they all fit")
end)

test("the Combinations page says so when what was pressed is no combination of controller buttons", function()
	Load()
	local panel = ns.Options.combosPanel
	Open(panel)
	M.printed = {}
	PressTogether(panel, {}, "PADDRIGHT")
	truthy(Printed("That was D%-pad Right on its own%. Hold LB and press another button with it%."), "one button: it names the button to hold")
	eq(ns.Options.caughtCombo, nil, "and takes nothing")
	SlashCmdList.FREECONTROL("hold ctrl none")
	M.printed = {}
	PressTogether(panel, {}, "PADDRIGHT")
	truthy(Printed("That was D%-pad Right on its own%. No button is set to be held yet: pick one above%."), "with no button to hold, it says to pick one")
	M.printed = {}
	PressTogether(panel, { "LCTRL" }, "F")
	truthy(Printed("That one ends in a key of the keyboard%. This page is for the controller's buttons"), "the keyboard's combinations belong to the game's own screen")
	eq(ns.Options.caughtCombo, nil, "nothing taken")
	local start
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame:GetText() == "Press one..." then start = frame end
	end
	M.EnterCombat()
	M.printed = {}
	start:GetScript("OnClick")(start)
	eq(ns.Options.comboCatcher:IsShown(), false, "no listening in a fight")
	truthy(Printed("Key bindings cannot be changed in combat"), "with the reason")
	M.LeaveCombat()
end)

test("the Other buttons page hears a combination too, and does not take it for one of FreeControl's buttons", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	PressTogether(ns.Options.buttonsPanel, { "PADLSHOULDER" }, "PAD1")
	eq(ns.Options.caughtKey, "CTRL-PAD1", "LB + A is heard as one")
	local row = rows[""]
	eq(row:GetText(), "Nothing", "it has no job, and is not FreeControl's A")
	row:GetScript("OnClick")(row)
	Pick(menus.last, "Ping (hold for the wheel)")
	eq(M.userBindings["CTRL-PAD1"], "TOGGLEPINGLISTENER", "and takes one: the game's own Ping key")
	M.commands = {}
	M.KeyDown("PADLSHOULDER")
	M.Tap("PAD1")
	M.KeyUp("PADLSHOULDER")
	eq(M.commands[1][1] .. " " .. M.commands[1][2], "TOGGLEPINGLISTENER down", "the game is given the press")
	eq(M.commands[2][1] .. " " .. M.commands[2][2], "TOGGLEPINGLISTENER up", "and the release, which is what sends a ping")
	M.printed = {}
	rows.LB:GetScript("OnClick")(rows.LB)
	PressTogether(ns.Options.buttonsPanel, {}, "PAD1")
	row:GetScript("OnClick")(row)
	truthy(Printed("A is FreeControl's A, so a key binding on it would never be reached%..*held together with another button it can have a job, on the Combinations page%."), "A alone is still FreeControl's, and the page says where a combination goes")
end)

test("the right stick click can be given the Ping key", function()
	local menus = UseMenus()
	Load()
	local rows = ButtonRows()
	rows["Right stick click"]:GetScript("OnClick")(rows["Right stick click"])
	Pick(menus.last, "Ping (hold for the wheel)")
	eq(M.userBindings.PADRSTICK, "TOGGLEPINGLISTENER", "bound to the game's own command")
	M.commands = {}
	M.Tap("PADRSTICK")
	eq(#M.commands, 2, "a press and a release go to the game")
	M.Tap("PAD4") -- the pointer comes out: the stick click is the right mouse button for as long
	M.Advance(0.02)
	eq(Binding("PADRSTICK"), "cmd:TURNORACTION", "while the pointer is out it clicks instead")
	M.Tap("PAD4")
	M.Advance(0.02)
	M.commands = {}
	M.Tap("PADRSTICK")
	eq(M.commands[1][1], "TOGGLEPINGLISTENER", "and pings again when the pointer is away")
end)

test("every control on the Combinations page has a tooltip, with and without combinations", function()
	M.userBindings = { ["CTRL-PADDDOWN"] = "TOGGLEWORLDMAP" }
	Load()
	local panel = ns.Options.combosPanel
	Open(panel)
	local function HoverAll(what)
		local seen = 0
		for index, control in ipairs(Hoverable(panel)) do
			if control:IsShown() then
				GameTooltip.lines = {}
				control:GetScript("OnEnter")(control)
				eq(type(GameTooltip.lines[1]), "string", what .. ", control " .. index .. ": a title")
				truthy(GameTooltip.lines[1] ~= "", what .. ", control " .. index .. ": a title that says something")
				eq(type(GameTooltip.lines[2]), "string", what .. ", control " .. index .. ": an explanation")
				control:GetScript("OnLeave")(control)
				seen = seen + 1
			end
		end
		return seen
	end
	eq(HoverAll("with one"), 5, "three buttons to hold, the one that listens, and the combination")
	M.userBindings["CTRL-PADDDOWN"] = nil
	M.Fire("UPDATE_BINDINGS")
	eq(HoverAll("with none"), 4, "and without the combination")
	eq(#M.luaErrors, 0, "hovering raises nothing")
end)

test("a button held as Shift makes combinations as well", function()
	local menus = UseMenus()
	Load()
	SlashCmdList.FREECONTROL("hold shift padpaddle1")
	eq(M.cvars.GamePadEmulateShift, "PADPADDLE1", "the paddle is the Shift key while it is held, not the left trigger")
	local panel = ns.Options.combosPanel
	Open(panel)
	PressTogether(panel, { "PADPADDLE1" }, "PADDUP")
	eq(ns.Options.caughtCombo, "SHIFT-PADDUP", "heard as the game spells it")
	local rows, order = ComboRows()
	eq(order[4], "Paddle 1 + D-pad Up", "and named by its buttons")
	rows[order[4]]:GetScript("OnClick")(rows[order[4]])
	Pick(menus.last, "Target party member 2")
	PressTogether(panel, { "PADLSHOULDER", "PADPADDLE1" }, "PADDUP")
	eq(ns.Options.caughtCombo, "CTRL-SHIFT-PADDUP", "with the bumper too: Ctrl is spelled before Shift")
	rows, order = ComboRows()
	eq(table.concat(order, ", ", 4), "LB + Paddle 1 + D-pad Up, Paddle 1 + D-pad Up", "three buttons together are another combination")
	M.commands = {}
	M.KeyDown("PADPADDLE1")
	M.Tap("PADDUP")
	M.KeyUp("PADPADDLE1")
	eq(M.commands[1][1], "TARGETPARTYMEMBER2", "Paddle 1 + D-pad Up does its job in play")
end)

test("switching mouse mode off says where the game's own pointer is switched off, unless it is off or there is none", function()
	Load()
	M.printed = {}
	SlashCmdList.FREECONTROL("mouse off")
	truthy(Printed("Mouse mode is off%. The game still brings its own pointer out when a window opens: to stop that too, untick \"The game may bring the pointer out\" on the Mouse mode page, or type /fc gamepointer off%.$"), "told about the second switch")
	SlashCmdList.FREECONTROL("mouse on")
	SlashCmdList.FREECONTROL("gamepointer off")
	M.printed = {}
	SlashCmdList.FREECONTROL("mouse off")
	eq(Printed("The game still brings its own pointer out"), false, "not told when the game's pointer is switched off already")
end)

test("a client without a stick pointer is told nothing about the game's pointer when mouse mode is switched off", function()
	SetGamePadCursorControl = nil
	Load()
	M.printed = {}
	SlashCmdList.FREECONTROL("mouse off")
	eq(Printed("The game still brings its own pointer out"), false, "there is no pointer to speak of")
	eq(ns.db.roles[6], "action", "and Y is a slot all the same")
end)

---------------------------------------------------------------------------
-- What was added for other ways of playing stays out of the way
---------------------------------------------------------------------------
-- Combinations, the switch for the game's own pointer, front targeting, Ping and the party
-- members are there for whoever asks for them. A setup that asks for none of them plays as it
-- did before they existed (version 1.7.0, which was run beside this one to check).
test("a setup whose bumpers turn the page is left exactly as it was: nothing new is switched on, bound or held", function()
	M.userBindings = { PADLSHOULDER = "CLICK FreeControlPagePrev:LeftButton", PADRSHOULDER = "CLICK FreeControlPageNext:LeftButton" }
	Load({ introShown = true, mouseStep = 2, plainKeys = { PADLSHOULDER = true, PADRSHOULDER = true } }) -- as 1.7.0 saved it
	eq(next(ns.db.standIns), nil, "no button is chosen to be held")
	eq(ns.db.gamePointer, true, "the game's own pointer is left to the game")
	eq(ns.db.frontTargeting, false, "and so is its pick of enemies")
	-- What 1.9.0 added, most of it contributed by another player: off, all of it.
	eq(ns.db.lockSets, false, "the triggers are held, not locked")
	eq(ns.db.wheelTriggers, false, "and are triggers with the pointer out too")
	eq(next(ns.db.layerRoles), nil, "every button of a trigger set is a slot")
	local header = M.frames.FreeControlHeader
	eq(header:GetAttribute("fc-lock-sets"), nil, "the bar was told none of it")
	eq(header:GetAttribute("fc-wheel"), nil, "nor that")
	for set = 1, 3 do
		for index = 1, 8 do
			eq(header:GetAttribute(("fc-kind-%d-%d"):format(set, index)), "click", "a slot")
			eq(header:GetAttribute(("fc-target-%d-%d"):format(set, index)), ("FreeControlKey%d_%d"):format(set, index), "bound to its own key button")
			eq(ns.Buttons.layerRole[set][index]:IsShown(), false, "with no job's picture over it")
		end
	end
	local changed = {}
	for name in pairs(ns.db.cvarBackup) do changed[#changed + 1] = name end
	table.sort(changed)
	eq(table.concat(changed, " "), "GamePadCursorAutoEnable GamePadCursorLeftClick GamePadCursorRightClick GamePadEmulateCtrl GamePadEmulateShift SoftTargetIconGameObject SoftTargetInteract SoftTargetInteractArc SoftTargetInteractRange interactKeyWarningTutorial",
		"the console variables changed are the eight that were changed before, the game's note that its Interact tip was read, and the one that had Esc bring the pointer out (a fix, further up)")
	eq(ns.db.windowPointer, false, "that one is off so that Esc opens the game menu, and the box that puts it back is unticked")
	eq(M.cvars.GamePadCursorForTargeting, "1", "the pointer still comes out to aim a spell")
	eq(M.cvars.SoftTargetEnemyArc, "2", "the enemy the game picks is as the game has it")
	eq(M.cvars.GamePadEmulateAlt, "none", "no button was made the Alt key")
	eq(M.cvars.GamePadEmulateCtrl, "none", "and the bumper with a job is a plain button, as before")
	eq(#M.savedBindings, 0, "no key binding was made or saved")
	for key in pairs(M.bindings) do
		eq(key:find("-", 1, true), nil, "FreeControl binds buttons, never a combination: " .. key)
	end
	for key, command in pairs(M.userBindings) do
		truthy(key == "PADLSHOULDER" or key == "PADRSHOULDER", "the player's own bindings are the two they made: " .. key .. " = " .. command)
	end
	M.Tap("PADRSHOULDER")
	ShowsPage(2, "RB still turns the page")
	M.used = {}
	M.KeyDown("PADLSHOULDER")
	ShowsPage(1, "LB turns it back the moment it is pressed: it is not held for anything")
	M.Tap("PADDRIGHT")
	M.KeyUp("PADLSHOULDER")
	eq(Used(), "183", "and D-pad Right pressed while LB is down is D-pad Right")
	local rows = ComboRows()
	eq(rows["Hold as Ctrl"]:GetText(), "No button", "the Combinations page shows no button held")
	eq(rows["Hold as Alt"]:GetText(), "No button", "for any of the three")
	eq(rows["Hold as Shift"]:GetText(), "No button", "and has changed nothing by being looked at")
	eq(M.cvars.GamePadEmulateCtrl, "none", "the bumper is still plain")
	eq(#M.savedBindings, 0, "and still nothing was bound")
end)

test("on a fresh install a held bumper changes nothing either, and Ping and the party members are bound to nothing", function()
	Load()
	eq(next(ns.db.standIns), nil, "no button is chosen to be held")
	eq(ns.db.cvarBackup.GamePadEmulateCtrl, nil, "the bumper is left exactly as the game has it")
	eq(ns.db.lockSets, false, "the triggers are held")
	eq(ns.db.wheelTriggers, false, "the wheel is not on them")
	eq(next(ns.db.layerRoles), nil, "and no button of a trigger set has a job")
	for _, job in ipairs(ns.Layout.OWN_JOBS) do
		eq(GetBindingKey(ns.Bindings.OWN_COMMANDS[job[1]]), nil, "nothing is bound to " .. job[2])
	end
	M.used, M.commands = {}, {}
	M.KeyDown("PADLSHOULDER")
	for _, key in ipairs({ "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD2", "PAD1" }) do M.Tap(key) end
	M.KeyUp("PADLSHOULDER")
	eq(Used(), "181,182,183,184", "with the bumper held the D-pad casts its own four slots")
	local commands = {}
	for index, command in ipairs(M.commands) do commands[index] = command[1] .. " " .. command[2] end
	eq(table.concat(commands, ", "), "INTERACTTARGET down, INTERACTTARGET up, TOGGLEGAMEMENU down, TOGGLEGAMEMENU up, JUMP down, JUMP up", "and X, B and A do what they do alone")
	for key, command in pairs(M.userBindings) do
		error("a fresh install has a binding nobody made: " .. key .. " = " .. command)
	end
	eq(#M.savedBindings, 0, "nothing was saved either")
	for _, cvar in ipairs({ "GamePadCursorForTargeting", "SoftTargetEnemyArc", "SoftTargetEnemy", "SoftTargetForce", "GamePadEmulateAlt" }) do
		eq(ns.db.cvarBackup[cvar], nil, cvar .. " is not touched")
	end
end)

---------------------------------------------------------------------------
-- Jobs contributed by apoguita: the party, grouping up, loot rolls
---------------------------------------------------------------------------
-- Several of these scenarios are his, changed where the job was built differently here.
local function Taps(...)
	for _, key in ipairs({ ... }) do M.Tap(key) end
end

test("four jobs step through the party in a fight, skipping the places nobody is in", function()
	local menus = UseMenus()
	Load()
	eq(GetBindingName(ns.Bindings.OWN_COMMANDS.FREECONTROL_PARTYNEXT), "FreeControl: target next party member", "the job has a name of its own as a key binding")
	ns.Options:OpenRoleMenu(ns.Buttons.action[0][1], 1)
	Pick(menus.last, "Target next party member")
	eq(ns.db.roles[1], "cmd:FREECONTROL_PARTYNEXT", "a button on the bar takes the job")
	eq(Binding("PADDLEFT"), "click:FreeControlPartyNext", "and is bound to the secure button for it")
	local rows = ButtonRows()
	rows["Paddle 1"]:GetScript("OnClick")(rows["Paddle 1"])
	Pick(menus.last, "Target previous party member")
	eq(M.userBindings.PADPADDLE1, "CLICK FreeControlPartyPrev:LeftButton", "and so does any other button, as a click on FreeControl's own")
	truthy(ns.Bindings:IsOwnCommand(M.userBindings.PADPADDLE1), "which counts as one of FreeControl's commands")
	truthy(ns.Options.Bind("PADPADDLE2", ns.Bindings.OWN_COMMANDS.FREECONTROL_PARTYFIRST), "first")
	truthy(ns.Options.Bind("PADPADDLE3", ns.Bindings.OWN_COMMANDS.FREECONTROL_PARTYLAST), "last")

	M.units = { party1 = true, party2 = true, party4 = true } -- nobody in the third place
	M.EnterCombat()
	local function Targeted() return table.concat(M.targeted, ",") end
	M.Tap("PADPADDLE1")
	eq(Targeted(), "party4", "previous, with nobody picked yet, is the last member there is")
	M.Tap("PADDLEFT")
	eq(Targeted(), "party4,party1", "next goes round to the first")
	M.Tap("PADDLEFT")
	eq(Targeted(), "party4,party1,party2", "and on to the second")
	M.Tap("PADDLEFT")
	eq(Targeted(), "party4,party1,party2,party4", "and past the empty place to the fourth")
	Taps("PADPADDLE2", "PADPADDLE3")
	eq(Targeted(), "party4,party1,party2,party4,party1,party4", "first and last, one target a press")
	M.Tap("PADPADDLE1")
	eq(Targeted(), "party4,party1,party2,party4,party1,party4,party2", "previous goes back from the member picked last, past the empty place")
	M.units = {}
	Taps("PADDLEFT", "PADPADDLE2")
	eq(#M.targeted, 7, "with no party nothing is targeted")
	M.LeaveCombat()
	eq(#M.luaErrors, 0, "and nothing was blocked")
end)

test("invite and ask to join run the game's own chat commands, in a fight too", function()
	Load({ roles = { "cmd:FREECONTROL_INVITE", "cmd:FREECONTROL_REQUESTINVITE", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "click:FreeControlGroupInvite", "Invite target on a button of the bar")
	M.Tap("PADDLEFT")
	eq(table.concat(M.macroLines, " | "), "/invite", "runs /invite, which invites the target; once for a press and its release")
	M.Tap("PADDUP")
	eq(M.macroLines[2], "/requestinvite", "Ask to join runs /requestinvite, which asks the target")
	M.EnterCombat()
	Taps("PADDLEFT", "PADDUP")
	eq(#M.macroLines, 4, "both work in a fight")
	M.LeaveCombat()
	ns.Options.Bind("PADPADDLE1", ns.Bindings.OWN_COMMANDS.FREECONTROL_INVITE)
	eq(M.userBindings.PADPADDLE1, "CLICK FreeControlGroupInvite:LeftButton", "and they go on any other button, as key bindings")
	M.Tap("PADPADDLE1")
	eq(#M.macroLines, 5, "which run them too")
end)

test("Leave party makes the call the game's own menu makes, on the press", function()
	Load({ roles = { "cmd:FREECONTROL_LEAVEPARTY", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "click:FreeControlGroupLeave", "the job on a button of the bar")
	M.Tap("PADDLEFT")
	eq(M.partiesLeft, 1, "left once, for a press and its release")
	eq(#M.macroLines, 0, "with no macro: nothing the game would ask leave for")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(M.partiesLeft, 2, "in a fight too")
	M.LeaveCombat()
	C_PartyInfo = nil
	M.Tap("PADDLEFT")
	eq(#M.luaErrors, 0, "and on a client without that call it does nothing rather than fail")
end)

test("Accept group invite or request says yes to the game's question about a group, and to no other", function()
	Load({ roles = { "cmd:FREECONTROL_ACCEPTGROUP", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "click:FreeControlGroupAccept", "the job on a button of the bar")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 0, "with nothing asked it does nothing")
	M.Ask("DELETE_ITEM")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 0, "a question about something else is not answered")
	M.Ask("PARTY_INVITE")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 1, "an invitation is accepted, once for a press and its release")
	eq(M.popupAnswers[1].which, "PARTY_INVITE", "that one")
	eq(M.popupAnswers[1].button, 1, "by its first button, Accept")
	M.Ask("GROUP_INVITE_CONFIRMATION")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(M.popupAnswers[2].which, "GROUP_INVITE_CONFIRMATION", "and so is someone asking to join, in a fight too")
	M.LeaveCombat()
end)

test("Target's menu opens the game's own menu for the target, and brings the pointer out to work it", function()
	Load({ roles = { "cmd:FREECONTROL_TARGETMENU", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "click:FreeControlGroupMenu", "the job on a button of the bar")
	M.Tap("PADDLEFT")
	M.Advance(0.02)
	eq(#M.menusOpened, 1, "the button is pressed with nobody targeted: the game has no menu to show")
	eq(M.PointerVisible(), false, "and the pointer stays away")
	M.target = "Friend"
	M.Tap("PADDLEFT")
	M.Advance(0.02)
	eq(M.menusOpened[2], "target", "with a target it is the target's menu")
	eq(M.PointerVisible(), true, "and the mouse pointer is out to pick from it")
	M.sealTarget = true
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(#M.menusOpened, 3, "in a fight too")
	M.LeaveCombat()
	SlashCmdList.FREECONTROL("mouse off")
	M.GameHidesPointer()
	M.printed = {}
	M.Tap("PADDLEFT")
	M.Advance(0.02)
	eq(#M.menusOpened, 4, "with mouse mode off the menu still opens")
	eq(M.cursorControl, false, "but the pointer is left to the mouse")
	eq(#M.printed, 0, "and nothing is said about a pointer nobody asked for")
	eq(#M.luaErrors, 0, "and nothing went wrong along the way")
end)

local ROLL_ROLES = { "cmd:FREECONTROL_ROLLNEED", "cmd:FREECONTROL_ROLLGREED", "cmd:FREECONTROL_ROLLPASS", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }

test("Need, Greed and Pass answer the items being rolled for, one at a press", function()
	Load({ roles = ROLL_ROLES, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "click:FreeControlLootNeed", "Need on a button of the bar")
	local function Made()
		local out = {}
		for index, made in ipairs(M.rollsMade) do out[index] = made.id .. ":" .. made.kind end
		return table.concat(out, " ")
	end
	M.Tap("PADDLEFT")
	eq(Made(), "", "with nothing being rolled for there is nothing to answer")
	truthy(Printed("No item is being rolled for"), "and it says so")
	M.rolls = { { id = 11, name = "Sword" }, { id = 12, name = "Ring" }, { id = 13, name = "Cloth", canNeed = false }, { id = 14, name = "Gem", canGreed = false } }
	M.Tap("PADDLEFT")
	eq(Made(), "11:1", "Need: the first item, once for a press and its release")
	truthy(Printed("Need: %[Sword%]"), "named in chat, so it is clear which item that was")
	M.Tap("PADDUP")
	eq(Made(), "11:1 12:2", "Greed: the next one, not the one already answered")
	M.Tap("PADDLEFT")
	eq(Made(), "11:1 12:2", "an item that cannot be needed is not")
	truthy(Printed("You cannot roll Need on %[Cloth%]"), "and it says why nothing happened")
	M.EnterCombat()
	M.Tap("PADDRIGHT")
	eq(Made(), "11:1 12:2 13:0", "Pass, in a fight too")
	M.LeaveCombat()
	M.Tap("PADDUP")
	eq(Made(), "11:1 12:2 13:0", "an item that cannot be rolled Greed on is not")
	truthy(Printed("You cannot roll Greed on %[Gem%]"), "said as well")
	M.Tap("PADDRIGHT")
	eq(Made(), "11:1 12:2 13:0 14:0", "Pass is always open")
	M.printed = {}
	M.Tap("PADDRIGHT")
	eq(Made(), "11:1 12:2 13:0 14:0", "every item answered: nothing more to do")
	truthy(Printed("No item is being rolled for"), "and it says so again")
	M.rolls = { { id = 15, name = "Staff" } }
	M.Tap("PADDLEFT")
	eq(Made(), "11:1 12:2 13:0 14:0 15:1", "a roll that starts later is answered like the first")
	ns.Options.Bind("PADPADDLE1", ns.Bindings.OWN_COMMANDS.FREECONTROL_ROLLPASS)
	eq(M.userBindings.PADPADDLE1, "CLICK FreeControlLootPass:LeftButton", "the jobs go on any other button too")
end)

test("an item that binds when picked up is confirmed by pressing the same roll again", function()
	Load({ roles = ROLL_ROLES, mouseStep = 2 })
	M.rolls = { { id = 21, name = "Helm", bop = true }, { id = 22, name = "Boots", bop = true }, { id = 23, name = "Gem" } }
	M.Tap("PADDLEFT")
	truthy(M.popups.CONFIRM_LOOT_ROLL, "Need on it: the game asks first")
	eq(#M.popupAnswers, 0, "and nothing is confirmed by one press")
	M.Tap("PADDLEFT")
	eq(#M.popupAnswers, 1, "Need again says yes to that question")
	eq(M.popupAnswers[1].which, "CONFIRM_LOOT_ROLL", "that one")
	eq(#M.rollsMade, 1, "without answering another item")
	M.Tap("PADDLEFT")
	eq(M.rollsMade[2].id, 22, "the next item: Need")
	truthy(M.popups.CONFIRM_LOOT_ROLL, "asked again")
	M.Tap("PADDRIGHT")
	eq(M.popups.CONFIRM_LOOT_ROLL, nil, "Pass instead takes the question back")
	eq(M.rollsMade[3].id .. ":" .. M.rollsMade[3].kind, "22:0", "and passes on that same item")
	eq(#M.popupAnswers, 1, "nothing more was confirmed")
	truthy(Printed("Pass instead: %[Boots%]"), "and chat says so")
	M.Tap("PADDUP")
	eq(M.rollsMade[4].id .. ":" .. M.rollsMade[4].kind, "23:2", "the third item: Greed, with no question")
end)

test("a job that targets a party member is dark while there is nobody for it to target", function()
	local roles = { "cmd:TARGETPARTYMEMBER1", "cmd:TARGETPARTYMEMBER3", "cmd:FREECONTROL_PARTYNEXT", "cmd:JUMP",
		"cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:FREECONTROL_PARTYLAST" }
	Load({ roles = roles, mouseStep = 2 })
	local function Shade(index)
		return ns.Buttons.role[index].fc.icon.calls.SetVertexColor[1]
	end
	eq(Shade(1), 0.4, "alone: Target party member 1 is dark")
	eq(Shade(2), 0.4, "and so is 3")
	eq(Shade(3), 0.4, "and next party member")
	eq(Shade(8), 0.4, "and last")
	eq(Shade(4), 1, "Jump is never dark")
	eq(Shade(5), 1, "nor Interact")
	M.units = { party1 = true }
	M.Fire("GROUP_ROSTER_UPDATE")
	eq(Shade(1), 1, "someone joined: their button is bright")
	eq(Shade(2), 0.4, "the third place is still empty")
	eq(Shade(3), 1, "next has someone to go to")
	eq(Shade(8), 1, "and so has last")
	M.units = { party1 = true, party3 = true }
	M.sealUnits = true
	M.EnterCombat()
	M.Fire("GROUP_ROSTER_UPDATE")
	eq(Shade(2), 1, "a third joined, in a fight where the game does not say who is there: taken as there")
	M.LeaveCombat()
	M.units = {}
	M.Fire("GROUP_ROSTER_UPDATE")
	eq(Shade(1), 0.4, "the party broke up: dark again")
	eq(Shade(3), 0.4, "all of them")
end)

test("every job a button on the bar can have has a picture of its own to wear", function()
	Load()
	local seen = 0
	for _, jobs in ipairs({ ns.Layout.COMMANDS, ns.Layout.MORE_JOBS, ns.Layout.OWN_JOBS }) do
		for _, job in ipairs(jobs) do
			local label, art = ns.Layout.GetCommandInfo(job[1])
			eq(label, job[2], "the name of " .. job[1])
			eq(art, job[3], "its picture")
			truthy(FileExists("FreeControl/Art/" .. art .. ".tga"), "the file for " .. job[2] .. ": " .. tostring(art))
			seen = seen + 1
		end
	end
	eq(seen, 12 + 13 + 17, "the game's twelve, thirteen more of the game's, and FreeControl's seventeen")
end)

test("the game's Key Bindings screen lists each page job under its real binding name", function()
	Load()
	local names = {}
	for name in ReadFile("FreeControl/Bindings.xml"):gmatch('<Binding name="([^"]+)"') do names[#names + 1] = name end
	for i, job in ipairs(ns.Layout.PAGE_JOBS) do
		eq(names[i], ns.Bindings.OWN_COMMANDS[job[1]], "same binding on and off the bar")
		eq(GetBindingName(names[i]), "FreeControl: " .. job[2]:lower(), "label")
	end
end)

---------------------------------------------------------------------------
-- A job on any button
---------------------------------------------------------------------------
test("a button of a trigger set can be given a job, and is a slot again when the job is taken away", function()
	local menus = UseMenus()
	Load()
	eq(ns.Layout.GetRole(1, 8), "action", "out of the box LT + A is a slot, like the other 23")
	eq(next(ns.db.layerRoles), nil, "with nothing written down for any of them")
	local panel = ns.Options.panel
	Open(panel)
	local chooser, rows
	local function Rows()
		rows = {}
		for _, frame in ipairs(M.all) do
			if frame:GetParent() == panel and frame.Sync and frame.GetText then
				local point = frame.__calls.SetPoint
				for _, label in ipairs(panel.__texts) do
					local at = label.calls.SetPoint
					if at and point and at[1] == "TOPLEFT" and at[2] == point[2] - 126 and at[3] == point[3] - 4 then
						rows[label:GetText() or ""] = frame
					end
				end
			end
		end
		chooser = rows["Buttons with"]
	end
	Rows()
	eq(chooser:GetText(), "No trigger", "the eight rows are the no-trigger buttons to begin with")
	eq(rows.A:GetText(), "Jump", "A jumps")
	chooser:GetScript("OnClick")(chooser)
	local labels = {}
	for index, item in ipairs(menus.last.items) do labels[index] = item.text end
	eq(table.concat(labels, " | "), "No trigger | LT | RT | LT + RT", "any of the four sets can be looked at")
	Pick(menus.last, "LT")
	eq(chooser:GetText(), "LT", "now they are the left set's")
	eq(rows.A:GetText(), "Action slot", "where A is a slot")
	rows.A:GetScript("OnEnter")(rows.A)
	truthy(GameTooltip.lines[2]:find("What this button does in the LT set%."), "the tip names the set")
	rows.A:GetScript("OnClick")(rows.A)
	for _, item in ipairs(menus.last.items) do
		truthy(item.text ~= "Mouse pointer on / off", "the mouse button is one of the no-trigger buttons: not offered here")
	end
	Pick(menus.last, "Next page")
	eq(ns.Layout.GetRole(1, 8), "cmd:FREECONTROL_NEXTPAGE", "LT + A turns the page")
	eq(ns.db.layerRoles[1][8], "cmd:FREECONTROL_NEXTPAGE", "which is written down")
	eq(rows.A:GetText(), "Next page", "and shown on its row")
	eq(ns.Buttons:IsActionSlot(1, 8), false, "it is no slot any more")
	eq(M.frames.FreeControlButton1_8:IsShown(), false, "its slot is off the bar")
	local stand = ns.Buttons.layerRole[1][8]
	truthy(stand:IsShown(), "and the job's picture is in its place")
	eq(stand.fc.icon:GetTexture(), ns.ART .. "Role-PageNext", "the page arrow")
	stand:GetScript("OnEnter")(stand)
	eq(GameTooltip.lines[1], "LT + A", "named for the set and the button")
	eq(GameTooltip.lines[2], "Next page", "and for the job")
	eq(Binding("PAD1"), "cmd:JUMP", "with no trigger A still jumps")
	M.EnterCombat()
	M.KeyDown("PADLTRIGGER")
	eq(Binding("PAD1"), "click:FreeControlPageNext", "with LT held A is the page arrow")
	M.Tap("PAD1")
	M.KeyUp("PADLTRIGGER")
	eq(ns.db.page, 2, "and turns the page, in a fight")
	eq(Slots(1), "213 214 215 216 217 218 219 -", "where the left set shows page 2's slots, and none for the button with the job")
	M.KeyDown("PADRTRIGGER")
	eq(Binding("PAD1"), "click:FreeControlKey2_8", "RT + A is the slot it always was")
	M.KeyUp("PADRTRIGGER")
	M.LeaveCombat()
	eq(ns.Buttons:IsActionSlot(1, 8), false, "the job is the same on every page")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Triggers: held%. Buttons of the trigger sets that are not slots: LT %+ A = cmd:FREECONTROL_NEXTPAGE$"), "status lists it")
	stand:GetScript("OnClick")(stand)
	eq(Selected(menus.last), "Next page", "clicked on the bar: its menu marks the job it has")
	Pick(menus.last, "Action slot")
	eq(ns.Layout.GetRole(1, 8), "action", "and it is made a slot again")
	eq(next(ns.db.layerRoles), nil, "nothing is left written down")
	truthy(M.frames.FreeControlButton1_8:IsShown(), "the slot is back")
	eq(stand:IsShown(), false, "and the picture gone")
	chooser:GetScript("OnClick")(chooser)
	Pick(menus.last, "No trigger")
	eq(rows.A:GetText(), "Jump", "back on the no-trigger buttons, A jumps as before")
	rows.A:GetScript("OnEnter")(rows.A)
	truthy(GameTooltip.lines[2]:find("^What this button does while no trigger is held%."), "and the tip is the one it had")
end)

test("a job on a button that changes with the stance takes the button out of the stance's set", function()
	M.class = "WARRIOR"
	M.form, M.bonusbar = 1, 1
	Load({ layerRoles = { [2] = { [1] = "cmd:FREECONTROL_PARTYNEXT" } } })
	eq(Slots(2), "- 266 267 268 269 270 271 272", "RT + D-pad Left has a job: no slot, in Battle Stance either")
	M.KeyDown("PADRTRIGGER")
	eq(Binding("PADDLEFT"), "click:FreeControlPartyNext", "it is bound to the job")
	eq(Binding("PADDUP"), "click:FreeControlKey2_2", "and its neighbour to the stance's slot")
	M.KeyUp("PADRTRIGGER")
end)

test("saved jobs for the trigger sets that make no sense are dropped", function()
	Load({ layerRoles = {
		[1] = { [8] = "cmd:JUMP", [9] = "cmd:JUMP", [2] = "fly", [3] = "action", [4] = "cmd:FREECONTROL_TOGGLECURSOR" },
		[0] = { [1] = "cmd:JUMP" },
		[4] = { [1] = "cmd:JUMP" },
		[2] = "everything",
		two = { [1] = "cmd:JUMP" },
	} })
	eq(ns.db.layerRoles[1][8], "cmd:JUMP", "a job on a button of a trigger set is kept")
	eq(ns.db.layerRoles[1][9], nil, "there is no ninth button")
	eq(ns.db.layerRoles[1][2], nil, "nor a job called fly")
	eq(ns.db.layerRoles[1][3], nil, "a slot is not written down")
	eq(ns.db.layerRoles[1][4], nil, "and the mouse button is a no-trigger button")
	eq(ns.db.layerRoles[0], nil, "the no-trigger buttons have their jobs elsewhere")
	eq(ns.db.layerRoles[4], nil, "there is no fifth set")
	eq(ns.db.layerRoles[2], nil, "a set's jobs are a list")
	eq(ns.db.layerRoles.two, nil, "and sets go by number")
	eq(Binding("PAD1"), "cmd:JUMP", "the bar works")
end)

test("a page arrow on a button of the bar turns the page, and a combination can have one of FreeControl's own jobs", function()
	M.userBindings = { ["CTRL-PADDUP"] = "CLICK FreeControlPartyNext:LeftButton" }
	Load({ roles = { "cmd:FREECONTROL_NEXTPAGE", "cmd:FREECONTROL_PREVPAGE", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" }, mouseStep = 2 })
	eq(Binding("PADDLEFT"), "click:FreeControlPageNext", "D-pad Left is the next page arrow")
	M.EnterCombat()
	M.Tap("PADDLEFT")
	eq(ns.db.page, 2, "it turns the page in a fight")
	eq(Slots(1), PAGE[2][1], "to page 2's slots")
	M.Tap("PADDUP")
	eq(ns.db.page, 1, "and D-pad Up turns it back")
	M.LeaveCombat()
	eq(ns.Buttons.role[1].fc.icon:GetTexture(), ns.ART .. "Role-PageNext", "each wears its arrow")
	local _, order = ComboRows()
	eq(order[4], "LB + D-pad Up", "a combination bound to one of FreeControl's own jobs is on the Combinations page")
	local rows = ComboRows()
	eq(rows["LB + D-pad Up"]:GetText(), "Target next party member", "with the job's name")
end)

---------------------------------------------------------------------------
-- Triggers that lock their set (contributed by apoguita; off unless asked for)
---------------------------------------------------------------------------
test("out of the box a set is up while its trigger is held, and the way back to the no-trigger set has nothing to do", function()
	M.userBindings = { PADPADDLE1 = "CLICK FreeControlSetRelease:LeftButton" }
	Load()
	eq(ns.db.lockSets, false, "the triggers do not lock")
	M.Tap("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 0, "a trigger pressed and let go leaves no set up")
	M.KeyDown("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "held, its set is up")
	M.Tap("PADPADDLE1")
	eq(ns.Bindings:GetActiveSet(), 1, "the job that takes a locked set down does nothing to a held one")
	M.KeyUp("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 0, "and let go, the set is down")
end)

test("with the triggers set to lock, a press puts a set up until the next press, in a fight too", function()
	M.userBindings = { PADPADDLE1 = "CLICK FreeControlSetRelease:LeftButton" }
	Load({ lockSets = true })
	local left, right = "PADLTRIGGER", "PADRTRIGGER"
	for _, combat in ipairs({ false, true }) do
		if combat then M.EnterCombat() end
		M.Tap(left)
		eq(ns.Bindings:GetActiveSet(), 1, "LT pressed and let go: the left set stays up")
		eq(Binding("PAD1"), "click:FreeControlKey1_8", "with its buttons bound")
		M.Tap(left)
		eq(ns.Bindings:GetActiveSet(), 0, "LT again takes it down")
		Taps(left, right)
		eq(ns.Bindings:GetActiveSet(), 2, "RT while the left set is up puts the right one up instead")
		M.Tap(right)
		eq(ns.Bindings:GetActiveSet(), 0, "RT again takes it down")
		M.KeyDown(left)
		M.KeyDown(right)
		M.KeyUp(right)
		M.KeyUp(left)
		eq(ns.Bindings:GetActiveSet(), 3, "both together: the set of both stays up")
		eq(Binding("PAD3"), "click:FreeControlKey3_5", "bound")
		M.KeyDown(right)
		M.KeyDown(left)
		M.KeyUp(left)
		M.KeyUp(right)
		eq(ns.Bindings:GetActiveSet(), 0, "both together again take it down, whichever is pressed first")
		M.Tap(right)
		M.Tap("PADPADDLE1")
		eq(ns.Bindings:GetActiveSet(), 0, "a button with the job takes a locked set down")
		eq(Binding("PAD1"), "cmd:JUMP", "and the no-trigger buttons are back")
		M.Tap("PADPADDLE1")
		eq(ns.Bindings:GetActiveSet(), 0, "pressed with no set up it changes nothing")
		M.KeyDown("PADPADDLE1")
		M.Tap(left)
		M.KeyUp("PADPADDLE1")
		eq(ns.Bindings:GetActiveSet(), 1, "it acts on its press: letting it go takes down nothing that was locked meanwhile")
		M.Tap(left)
		if combat then M.LeaveCombat() end
	end
end)

test("locking is a tick box and a chat command, and a locked set does not outlive the setting", function()
	Load()
	local panel = ns.Options.panel
	Open(panel)
	local box = TickBox(panel, "Triggers lock their set")
	eq(box:GetChecked(), false, "not ticked unless asked for")
	box:GetScript("OnEnter")(box)
	truthy(GameTooltip.lines[2]:find("^Unticked, a set is up for as long as you hold its trigger%."), "the tip says what each way is")
	Tick(box, true)
	eq(ns.db.lockSets, true, "ticked: saved")
	M.Tap("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "and the triggers lock")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("Triggers: lock their set%."), "status says so")
	SlashCmdList.FREECONTROL("triggers hold")
	eq(ns.db.lockSets, false, "switched back from chat")
	eq(box:GetChecked(), false, "the box follows")
	eq(ns.Bindings:GetActiveSet(), 0, "and the set that was locked is down")
	M.Tap("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 0, "a tap leaves nothing up again")
	SlashCmdList.FREECONTROL("triggers lock")
	eq(ns.db.lockSets, true, "and on from chat")
	eq(ns.Bindings:GetActiveSet(), 0, "the set that was locked before does not come back with the setting")
	M.Tap("PADRTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 2, "which locks")
	SlashCmdList.FREECONTROL("off")
	SlashCmdList.FREECONTROL("on")
	eq(ns.Bindings:GetActiveSet(), 0, "FreeControl switched off and on starts with no set up")
end)

---------------------------------------------------------------------------
-- The mouse wheel on the triggers (contributed by apoguita; off unless asked for)
---------------------------------------------------------------------------
test("out of the box the triggers are triggers while the pointer is out", function()
	Load()
	eq(ns.db.wheelTriggers, false, "the wheel is not on the triggers")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(M.PointerVisible(), true, "the pointer is out")
	eq(Binding("PADLTRIGGER"), "click:FreeControlTrigger1", "and LT is still the left trigger")
	M.KeyDown("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "which puts its set up")
	M.KeyUp("PADLTRIGGER")
	eq(M.zoomed, 0, "nothing was zoomed")
end)

test("with the wheel on the triggers, they scroll while the pointer is out and are triggers when it is away", function()
	Load()
	SlashCmdList.FREECONTROL("wheel on")
	eq(ns.db.wheelTriggers, true, "saved")
	eq(Binding("PADLTRIGGER"), "click:FreeControlTrigger1", "with the pointer away LT is the left trigger")
	M.EnterCombat()
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(Binding("PADLTRIGGER"), "click:FreeControlWheel1", "the pointer comes out, in a fight: LT is the wheel, up")
	eq(Binding("PADRTRIGGER"), "click:FreeControlWheel2", "and RT the wheel, down")
	M.Tap("PADLTRIGGER")
	eq(M.zoomed, 1, "over the world one press zooms the camera in a notch")
	eq(ns.Bindings:GetActiveSet(), 0, "and puts no set up")
	M.Tap("PADRTRIGGER")
	M.Tap("PADRTRIGGER")
	eq(M.zoomed, -1, "RT zooms out")
	local list = CreateFrame("Frame", nil, UIParent)
	local row = CreateFrame("Frame", nil, list)
	local turned = {}
	list:SetScript("OnMouseWheel", function(_, direction) turned[#turned + 1] = direction end)
	M.mouseOver = row
	M.Tap("PADLTRIGGER")
	M.Tap("PADRTRIGGER")
	eq(table.concat(turned, ","), "1,-1", "over a window that scrolls, the window is given the wheel: the frame under the pointer or the first above it that takes it")
	eq(M.zoomed, -1, "and the camera is left alone")
	M.KeyDown("PADLTRIGGER")
	eq(#turned, 3, "held: one notch at once")
	M.Advance(0.2)
	eq(#turned, 3, "and no more for a moment")
	M.Advance(0.2)
	eq(#turned, 4, "then it goes on turning")
	M.Advance(0.1)
	eq(#turned, 5, "at a steady pace")
	M.KeyUp("PADLTRIGGER")
	M.Advance(0.5)
	eq(#turned, 5, "until it is let go")
	M.KeyDown("PADRTRIGGER")
	M.Tap("PAD4")
	M.Advance(0.5)
	eq(M.PointerVisible(), false, "the pointer is put away with RT still held")
	eq(#turned, 6, "and the wheel stops with it")
	M.KeyUp("PADRTRIGGER")
	eq(Binding("PADLTRIGGER"), "click:FreeControlTrigger1", "LT is the left trigger again")
	M.KeyDown("PADLTRIGGER")
	eq(ns.Bindings:GetActiveSet(), 1, "and puts its set up")
	M.KeyUp("PADLTRIGGER")
	M.LeaveCombat()
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	truthy(Printed("While the pointer is out the two triggers turn the mouse wheel%."), "status says the wheel is on them")
	SlashCmdList.FREECONTROL("wheel off")
	M.Tap("PAD4")
	M.Advance(0.02)
	eq(Binding("PADLTRIGGER"), "click:FreeControlTrigger1", "switched off, LT stays a trigger with the pointer out")
	M.printed = {}
	SlashCmdList.FREECONTROL("status")
	eq(Printed("turn the mouse wheel"), false, "and status no longer says otherwise")
end)

test("the wheel has a tick box on the Mouse mode page, and a client without a pointer has no wheel", function()
	Load()
	local panel = ns.Options.mousePanel
	Open(panel)
	local box = TickBox(panel, "Triggers turn the mouse wheel")
	eq(box:GetChecked(), false, "not ticked unless asked for")
	Tick(box, true)
	eq(ns.db.wheelTriggers, true, "ticked: saved")
	eq(M.frames.FreeControlHeader:GetAttribute("fc-wheel"), true, "and the bar is told")
	SlashCmdList.FREECONTROL("wheel off")
	eq(box:GetChecked(), false, "the box follows what is typed in chat")
	eq(M.frames.FreeControlHeader:GetAttribute("fc-wheel"), nil, "and the bar is told that too")
end)

test("a client without a stick pointer has no wheel on its triggers", function()
	SetGamePadCursorControl = nil
	Load({ wheelTriggers = true })
	eq(M.frames.FreeControlHeader:GetAttribute("fc-wheel"), nil, "there is no pointer to be out")
	eq(Binding("PADLTRIGGER"), "click:FreeControlTrigger1", "LT is the left trigger")
end)

test("saved settings for the lock and the wheel that make no sense go back to off", function()
	Load({ lockSets = "yes", wheelTriggers = 1 })
	eq(ns.db.lockSets, false, "the triggers are held")
	eq(ns.db.wheelTriggers, false, "and the wheel is not on them")
end)

test("Reset position, beside Lock position, puts the bar back where it started at its normal size", function()
	Load({ point = { 120, 400 }, scale = 1.4 })
	local panel = ns.Options.panel
	Open(panel)
	local reset
	for _, frame in ipairs(M.all) do
		if frame:GetParent() == panel and frame:GetText() == "Reset position" then reset = frame end
	end
	local lock = TickBox(panel, "Lock position")
	eq(reset.__calls.SetPoint[3], lock.__calls.SetPoint[3] - 2, "the button sits on the tick box's row")
	reset:GetScript("OnClick")(reset)
	eq(ns.db.point[1], ns.DEFAULTS.point[1], "back across")
	eq(ns.db.point[2], ns.DEFAULTS.point[2], "and down")
	eq(ns.db.scale, ns.DEFAULTS.scale, "at its normal size")
end)
