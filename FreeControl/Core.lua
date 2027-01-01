local ADDON, ns = ...

-- Exposed for /run debugging. One piece of Blizzard's code does read it: the setup of the Key
-- Bindings screen looks every binding category up as a global by its name, and ours is called
-- "FreeControl" (Bindings.xml). It finds a table where it wants a text and uses the name itself.
_G.FreeControl = ns

ns.name = ADDON
ns.version = C_AddOns.GetAddOnMetadata(ADDON, "Version") or "dev"
ns.ART = "Interface\\AddOns\\" .. ADDON .. "\\Art\\"

---------------------------------------------------------------------------
-- Saved settings
---------------------------------------------------------------------------
-- Slot order everywhere in this addon (same as Blizzard's controller bars):
--        2            6
--     1     3      5     7        1-4 = D-pad left/up/right/down
--        4            8           5-8 = face left/top/right/bottom
local DEFAULTS = {
	enabled = true,
	lockSets = false,      -- a trigger pressed once keeps its set up until it is pressed again; off, a set is up while its trigger is held
	locked = true,
	scale = 1,
	point = { 0, 270 },    -- centre of the bar, measured from the bottom-centre of the screen
	activeScale = 1.2,     -- the set you are holding grows by this much
	inactiveAlpha = 0.8,   -- the other sets fade to this
	cooldownNumbers = true, -- count down the seconds left on a slot that is on cooldown
	procGlow = true,       -- glow a button whose spell has procced, or has come free for a moment
	keepRanks = true,      -- move a spell on the controller's slots up when a new rank of it is learned
	ranks = {},            -- per character, what Ranks.lua last saw in each slot
	labelStyle = "auto",   -- auto | xbox | playstation | nintendo
	slotSource = "gamepad", -- gamepad (Blizzard's controller-bar slots) | bars (regular action bar slots)
	page = 1,              -- which of Blizzard's three controller-bar pages to show (gamepad source only)
	pages = true,          -- the page can be turned; off, the bar stays on the one above
	showPager = true,      -- the page selector under the bottom set (pages can be turned without it, by a bound button)
	stanceSet = "auto",    -- what changes with your stance or form: one of Layout.STANCE_CHOICES
	manageGamepad = true,  -- turn controller input (GamePadEnable) on while FreeControl is active
	softInteract = true,   -- make the Interact command pick nearby loot, NPCs and objects by itself
	interactReach = true,  -- use the Gamepad UI's wider interact arc and range
	frontTargeting = false, -- the enemy the game picks for you has to be in front of you, as in Gamepad UI mode
	keys = { "PADDLEFT", "PADDUP", "PADDRIGHT", "PADDDOWN", "PAD3", "PAD4", "PAD2", "PAD1" },
	modKeys = { "PADLTRIGGER", "PADRTRIGGER" },
	-- What the eight buttons do while no trigger is held:
	--   "action"      an action slot you can drop things into
	--   "pass"        FreeControl leaves the button to your own key binding
	--   "cmd:<NAME>"  run a game command (the names used by the Key Bindings screen)
	-- The top face button (Y) is the mouse button; its role is Layout.CURSOR_ROLE, see Mouse.lua.
	roles = { "action", "action", "action", "action", "cmd:INTERACTTARGET", "cmd:FREECONTROL_TOGGLECURSOR", "cmd:TOGGLEGAMEMENU", "cmd:JUMP" },
	-- The same for a button of a trigger set: [set 1-3][button 1-8]. One that is not in here is an
	-- action slot, which is what all 24 are until the player gives one a job.
	layerRoles = {},
	-- The two buttons that are the mouse buttons while the controller's mouse cursor is out: a
	-- button name, or "game" to leave that one to the game's own setting.
	mouseMode = true,      -- a button on the bar brings the mouse pointer out; off, that button is an action slot
	mouseIndex = 6,        -- the no-trigger button that was the mouse button when mouse mode was switched off
	gamePointer = true,    -- the game may bring its own mouse pointer out (a window opens, a spell is aimed); off, it is told not to
	windowPointer = false, -- with mouse mode on: a window that opens, and the Esc key, bring the pointer out (the game's own rule); off, Esc opens the game menu
	wheelTriggers = false, -- while the pointer is out the two triggers turn the mouse wheel, up and down (Mouse.lua)
	clickLeft = "PADLSTICK",
	clickRight = "PADRSTICK",
	cursorSpeed = 1,       -- how fast the stick moves the mouse cursor, as a multiple of the player's own setting
	mouseHintShown = false, -- the chat line that explains the clicks, said the first time the pointer comes out
	mouseStep = 0,         -- how far this setup has been brought along by GiveMouseButton
	stanceNoteShown = false, -- the chat line telling a Druid which buttons change with the form
	formNotes = {},        -- per character: has been told about a shapeshift on a button that changes with the form
	plainKeys = {},        -- buttons given a job on the Other buttons page: they are no modifier stand-ins while we are active
	standIns = {},         -- [Ctrl | Alt | Shift] = the button chosen to be held for combinations, or "none"; one not in here is as the game has it
	cvarBackup = {},       -- the player's own value of every console variable we changed
	cvarApplied = {},      -- the value we changed it to
	introShown = false,
}
ns.DEFAULTS = DEFAULTS

local function CopyDefaults(dst, src)
	for key, value in pairs(src) do
		if type(value) == "table" then
			if type(dst[key]) ~= "table" then
				dst[key] = {}
			end
			CopyDefaults(dst[key], value)
		elseif dst[key] == nil then
			dst[key] = value
		end
	end
	return dst
end

local function IsOneOf(value, ...)
	for i = 1, select("#", ...) do
		if value == select(i, ...) then
			return true
		end
	end
	return false
end
ns.IsOneOf = IsOneOf

-- Saved variables are plain text the player can edit, and they outlive versions of this addon,
-- so anything out of range goes back to its default instead of breaking the bars later.
local function IsRole(value)
	return type(value) == "string" and (value == "action" or value == "pass" or value:match("^cmd:[%w_]+$") ~= nil)
end

local function Sanitize(db)
	local function Reset(key)
		local default = DEFAULTS[key]
		db[key] = type(default) == "table" and CopyTable(default) or default
	end
	if type(db.scale) ~= "number" or db.scale < 0.4 or db.scale > 2.5 then Reset("scale") end
	if type(db.activeScale) ~= "number" or db.activeScale < 1 or db.activeScale > 1.6 then Reset("activeScale") end
	if type(db.inactiveAlpha) ~= "number" or db.inactiveAlpha < 0.2 or db.inactiveAlpha > 1 then Reset("inactiveAlpha") end
	if type(db.cursorSpeed) ~= "number" or db.cursorSpeed < 0.25 or db.cursorSpeed > 4 then Reset("cursorSpeed") end
	if not IsOneOf(db.page, 1, 2, 3) then Reset("page") end
	if not IsOneOf(db.labelStyle, "auto", "xbox", "playstation", "nintendo") then Reset("labelStyle") end
	if not IsOneOf(db.slotSource, "gamepad", "bars") then Reset("slotSource") end
	if not IsOneOf(db.stanceSet, unpack(ns.Layout.STANCE_CHOICES)) then Reset("stanceSet") end
	if type(db.point[1]) ~= "number" or type(db.point[2]) ~= "number" then
		Reset("point")
	end
	for i = 1, 8 do
		if type(db.keys[i]) ~= "string" or db.keys[i] == "" then db.keys[i] = DEFAULTS.keys[i] end
		if not IsRole(db.roles[i]) then
			db.roles[i] = DEFAULTS.roles[i]
		end
	end
	for set, roles in pairs(db.layerRoles) do
		if not IsOneOf(set, 1, 2, 3) or type(roles) ~= "table" then
			db.layerRoles[set] = nil
		else
			for index, role in pairs(roles) do
				-- The mouse button is one of the no-trigger buttons, and a slot is what a button is
				-- when nothing is written down for it.
				if not IsOneOf(index, 1, 2, 3, 4, 5, 6, 7, 8) or not IsRole(role) or role == "action" or ns.Layout.IsCursorRole(role) then
					roles[index] = nil
				end
			end
		end
	end
	for i = 1, 2 do
		if type(db.modKeys[i]) ~= "string" or db.modKeys[i] == "" then db.modKeys[i] = DEFAULTS.modKeys[i] end
	end
	-- A click button has to be a button name. It cannot be a trigger (a held trigger must stay a
	-- trigger) and the two clicks cannot share one; either falls back to the game's own setting.
	for _, key in ipairs({ "clickLeft", "clickRight" }) do
		local value = db[key]
		if type(value) ~= "string" or value == "" or (value ~= "game" and value ~= value:upper()) then
			value = DEFAULTS[key]
		end
		if value == db.modKeys[1] or value == db.modKeys[2] then
			value = "game"
		end
		db[key] = value
	end
	if db.clickLeft == db.clickRight then
		db.clickRight = "game"
	end
	for character, record in pairs(db.ranks) do
		if type(record) ~= "table" then db.ranks[character] = nil end
	end
	for character, told in pairs(db.formNotes) do
		if told ~= true then db.formNotes[character] = nil end
	end
	for key, plain in pairs(db.plainKeys) do
		if type(key) ~= "string" or key ~= key:upper() or plain ~= true then db.plainKeys[key] = nil end
	end
	db.mouseTipShown = nil -- used by 1.2.0 only
	-- Version 1.3.0 kept its own notes on the mouse button. Its "given" meant the button had no
	-- job before, which is what "pass" says now; anything else it wrote is dropped.
	db.mouseButtonSet = nil
	if db.mouseNews == "given" then
		db.mouseNews = "pass"
	end
	if type(db.mouseStep) ~= "number" then Reset("mouseStep") end
	if db.mouseNews ~= nil and not IsRole(db.mouseNews) then db.mouseNews = nil end
	for _, key in ipairs({ "pages", "showPager", "mouseMode", "gamePointer", "windowPointer", "frontTargeting", "lockSets", "wheelTriggers" }) do
		if type(db[key]) ~= "boolean" then Reset(key) end
	end
	for modifier, button in pairs(db.standIns) do
		local isName = type(button) == "string" and button ~= "" and (button == "none" or button == button:upper())
		if not IsOneOf(modifier, "Ctrl", "Alt", "Shift") or not isName then db.standIns[modifier] = nil end
	end
	if not IsOneOf(db.mouseIndex, 1, 2, 3, 4, 5, 6, 7, 8) then Reset("mouseIndex") end
	-- With mouse mode off no button is the mouse button: one that still says so is an action slot.
	if not db.mouseMode then
		for index = 8, 1, -1 do
			if ns.Layout.IsCursorRole(db.roles[index]) then
				db.roles[index], db.mouseIndex = "action", index
			end
		end
	end
end

---------------------------------------------------------------------------
-- Output
---------------------------------------------------------------------------
local PREFIX = "|cff5fd7ffFreeControl|r: "
function ns.Print(...)
	local parts = {}
	for i = 1, select("#", ...) do
		parts[i] = tostring((select(i, ...)))
	end
	print(PREFIX .. table.concat(parts, " "))
end

---------------------------------------------------------------------------
-- Sealed values
---------------------------------------------------------------------------
-- While the game's addon restrictions are in force (in combat, among other times) some of what
-- it tells an addon comes back sealed: a "secret" value that can be stored and passed on, but not
-- compared, calculated with or handed to most game functions. Doing any of that is an error on
-- the spot. Blizzard's interface code marks which answers can be sealed (SecretWhen... in
-- Blizzard_APIDocumentationGenerated); nothing in this addon may read one of those.
function ns.IsSealed(value)
	return issecretvalue ~= nil and issecretvalue(value)
end

-- For /fc status and /fc trace: "yes", "no", or that this client cannot say.
function ns.DescribeSealing()
	local secrets = C_Secrets
	if not (secrets and secrets.HasSecretRestrictions) then
		return "this client does not say"
	end
	if not secrets.HasSecretRestrictions() then
		return "no"
	end
	return secrets.ShouldCooldownsBeSecret and secrets.ShouldCooldownsBeSecret() and "yes, and cooldowns are sealed right now"
		or "yes, but cooldowns are not sealed right now"
end

---------------------------------------------------------------------------
-- Errors
---------------------------------------------------------------------------
-- The game hides addon errors unless the player has switched them on, so an error in the code
-- that draws the bar would end that update without anyone seeing why. Code run through ns.Try
-- still hands every error to the game's own error handler, exactly as an uncaught one would be;
-- on top of that the first one is said in chat and they are kept for /fc status, so a problem
-- can be reported even with errors hidden. One failing handler or button does not stop the next.
local MAX_PROBLEMS = 8 -- different errors kept; repeats of a kept one are only counted
local problems = {}    -- { text = "...", count = n }, in order of first appearance
local problemByKey = {}
local saidError, saidRefusal = false, false

-- Keeps a problem under `key`, or counts it once more. Returns it, and true when it is new;
-- nothing when the list is full.
local function Record(key, text)
	local problem = problemByKey[key]
	if problem then
		problem.count = problem.count + 1
		return problem, false
	elseif #problems >= MAX_PROBLEMS then
		return nil
	end
	problem = { text = text, count = 1 }
	problems[#problems + 1] = problem
	problemByKey[key] = problem
	return problem, true
end

local function OnError(message)
	local text = tostring(message)
	local _, new = Record(text, text)
	if new then
		if not saidError then
			saidError = true
			ns.Print("|cffff4040Something went wrong inside FreeControl|r, so part of the bar may not be updating. Type /fc status to see the error.")
		end
		if ns.Trace then
			ns.Trace:Add("ERROR " .. text)
		end
	end
	geterrorhandler()(message)
	return message
end

-- Runs fn(...). Returns true and what it returned, or false after reporting what went wrong.
function ns.Try(fn, ...)
	return xpcall(fn, OnError, ...)
end

function ns.GetProblems()
	return problems
end

---------------------------------------------------------------------------
-- Calls the game refuses
---------------------------------------------------------------------------
-- The game refuses some calls from addons, in a fight above all. That is not an error in Lua:
-- the call simply does nothing and the game announces it with one of two events, which nobody
-- sees. They are kept with the errors, so that a button that quietly does nothing can be traced.
--
-- The event carries a name for the call, and on this client the name is as a rule "UNKNOWN()",
-- whatever the call was: other addons' reports show it for a console variable, a frame and a chat
-- message alike. So the name tells nothing, and up to 1.10.7 that name was all /fc status had. What does tell the calls apart is
-- where the call was made from and when. The game sends the event while the refused call is still
-- being made (the documentation marks it synchronous), so the lines of code that led to it can
-- be read off at that very moment, and the rest is known here: whether a fight was on, how long
-- after login it was, which of the game's events was being answered, and which step of its own
-- FreeControl had named (ns.Doing).
local MAX_CHAIN = 10 -- lines of the way there that are kept

local doing, doingAt -- the step named by ns.Doing, and the frame it was named in
local handling       -- the game event being answered, set by the dispatcher below
local loginTime      -- when PLAYER_LOGIN came

-- Frames are counted, to know whether two things happened in the same one.
local frameCount = 0
CreateFrame("Frame"):SetScript("OnUpdate", function()
	frameCount = frameCount + 1
end)

-- Runs fn(...) under a name, for a report of a refusal to carry: "setting SoftTargetInteract to
-- 3". A step that ends in an error leaves its name behind, so a name only counts in the frame
-- it was given in: a refusal comes while the call is being made, never a frame later.
function ns.Doing(what, fn, ...)
	local before, beforeAt = doing, doingAt
	doing, doingAt = what, frameCount
	local function Done(...)
		doing, doingAt = before, beforeAt
		return ...
	end
	return Done(fn(...))
end

-- The way to a call, innermost first, from what the game says of its stack: "CVars.lua:247" for
-- a line of this addon, "Blizzard_SharedXMLBase/CvarUtil.lua:13" for a line of anyone else's,
-- and the name alone for one of the game's own functions where it has one ("SetCVar").
local function Chain(raw)
	if type(raw) ~= "string" then
		return nil
	end
	local parts = {}
	for line in raw:gmatch("[^\r\n]+") do
		local folder, file, number = line:match("([^/\\\"@%[%]%s]+)[/\\]([^/\\\"@%[%]]+%.lua)[\"%]]*:(%d+)")
		local part
		if file then
			part = (folder == ADDON and "" or folder .. "/") .. file .. ":" .. number
		else
			part = line:match("in function [`'\"]([%w_%.:]+)[`'\"]")
		end
		if part and part ~= parts[#parts] and #parts < MAX_CHAIN then
			parts[#parts + 1] = part
		end
	end
	return #parts > 0 and table.concat(parts, " < ") or nil
end

-- A call that is refused once is often refused again and again from the same place, so the way
-- there is worked out once for each account of the stack (and for a handful of them at most).
local MAX_ACCOUNTS = 40
local chains, accounts = {}, 0

local function Way(raw)
	if type(raw) ~= "string" then
		return nil
	end
	local known = chains[raw]
	if known ~= nil then
		return known or nil
	end
	local chain = Chain(raw)
	if accounts < MAX_ACCOUNTS then
		accounts = accounts + 1
		chains[raw] = chain or false
	end
	return chain
end

local function NoteRefusal(event, what, raw)
	local now = GetTime()
	local fight = InCombatLockdown() and true or false
	local step = doing ~= nil and doingAt == frameCount and doing or nil
	local where = Way(raw)
	local key = table.concat({ event, tostring(what), fight and "fight" or "calm", step or "", handling or "", where or "" }, "|")
	local problem, new = Record(key, ("The game refused to let FreeControl call %s."):format(tostring(what)))
	if not new then
		return
	end
	problem.refusal = {
		forbidden = event == "ADDON_ACTION_FORBIDDEN",
		fight = fight,
		step = step,
		event = handling,
		where = where,
		after = loginTime and (now - loginTime) or nil,
	}
	if not saidRefusal then
		saidRefusal = true
		ns.Print("|cffff4040The game refused something FreeControl asked of it.|r That can be harmless. Type /fc status to see what it was and where it came from.")
	end
	if ns.Trace then
		ns.Trace:Add("REFUSED " .. table.concat(ns.DescribeProblem(problem), " "))
	end
end

-- What /fc status and /fc trace say of a problem: one line for an error, and for a refusal a
-- second and a third with when it was and where it was asked from.
function ns.DescribeProblem(problem)
	local lines = { problem.text }
	local refusal = problem.refusal
	if not refusal then
		return lines
	end
	local when
	if not refusal.after then
		when = "while the game was still loading"
	elseif refusal.after < 90 then
		when = ("%d seconds after login"):format(math.floor(refusal.after + 0.5))
	else
		when = ("%d minutes after login"):format(math.floor(refusal.after / 60 + 0.5))
	end
	local parts = { when, refusal.fight and "in a fight" or "out of a fight" }
	if refusal.step then
		parts[#parts + 1] = "while " .. refusal.step
	end
	if refusal.event then
		parts[#parts + 1] = "answering " .. refusal.event
	end
	lines[#lines + 1] = ("First time: %s.%s"):format(table.concat(parts, ", "),
		refusal.forbidden and " The game says this one is never allowed to an addon." or "")
	lines[#lines + 1] = refusal.where and ("Asked from: " .. refusal.where)
		or "The game gave no trace of where it was asked from."
	return lines
end

-- A frame of its own, and no ns.Try around the look at the stack: what the game says of the
-- stack starts with whoever called this function, and that has to be the game itself.
local refusals = CreateFrame("Frame")
refusals:RegisterEvent("ADDON_ACTION_BLOCKED")
refusals:RegisterEvent("ADDON_ACTION_FORBIDDEN")
refusals:SetScript("OnEvent", function(_, event, addon, what)
	if addon ~= ADDON then
		return
	end
	local raw = type(debugstack) == "function" and debugstack(2, 30, 0) or nil
	ns.Try(NoteRefusal, event, what, raw)
end)

---------------------------------------------------------------------------
-- Events: modules register handlers here, Core owns the single event frame
---------------------------------------------------------------------------
local eventFrame = CreateFrame("Frame")
local handlers = {}

function ns.On(event, fn)
	if not handlers[event] then
		handlers[event] = {}
		eventFrame:RegisterEvent(event)
	end
	table.insert(handlers[event], fn)
end

-- The event being answered is noted for a report of a refusal (above). One event can arrive
-- inside another: the one outside is put back when the one inside is done.
eventFrame:SetScript("OnEvent", function(_, event, ...)
	local outside = handling
	handling = event
	for _, fn in ipairs(handlers[event]) do
		ns.Try(fn, event, ...)
	end
	handling = outside
end)

---------------------------------------------------------------------------
-- Combat: protected frames and bindings can only be changed out of combat
---------------------------------------------------------------------------
local pending, order = {}, {}

-- Runs fn now, or as soon as combat ends. A later call with the same key replaces the earlier one.
-- Returns true when it ran right away.
function ns.RunOutOfCombat(key, fn)
	if InCombatLockdown() then
		if not pending[key] then
			order[#order + 1] = key
		end
		pending[key] = fn
		return false
	end
	fn()
	return true
end

ns.On("PLAYER_REGEN_ENABLED", function()
	local keys = order
	order = {}
	for _, key in ipairs(keys) do
		local fn = pending[key]
		pending[key] = nil
		fn()
	end
end)

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
-- Blizzard's own Gamepad UI ("Enable Gamepad UI" in Options > Gamepad) has its own cross hotbar and
-- rebinds the same buttons. FreeControl is for the normal interface, so it stands down while that is on.
-- Changing that option reloads the UI, so checking once per load is enough.
function ns.IsGamepadUI()
	return C_InputInterfaceStyle ~= nil
		and Enum.InputDeviceInterfaceType ~= nil
		and C_InputInterfaceStyle.GetCurrentStyle() == Enum.InputDeviceInterfaceType.Gamepad
end

function ns.IsActive()
	return ns.db.enabled and not ns.IsGamepadUI()
end

local built = false

-- Applies every setting. Out of combat only; use ns.RequestRefresh from anywhere else.
function ns.Refresh()
	if ns.IsActive() then
		-- Each step has a name, for a report of something the game refused (ns.Doing). The console
		-- variables name theirs one by one.
		if not built then
			ns.Doing("building the bar", ns.Bars.Create, ns.Bars)
			ns.Doing("building the buttons", ns.Buttons.Create, ns.Buttons)
			ns.Doing("building the secure header", ns.Bindings.Create, ns.Bindings)
			built = true
		end
		ns.CVars:Apply()
		ns.Doing("pointing the buttons at their slots", ns.Buttons.Assign, ns.Buttons)
		ns.Doing("placing the bar", ns.Bars.Apply, ns.Bars)
		ns.Doing("binding the buttons", ns.Bindings.Apply, ns.Bindings)
		ns.Mouse:Apply()
		ns.Ranks:CheckSoon() -- ranks learned while FreeControl was off or idle
	else
		if built then
			ns.Doing("unbinding the buttons", ns.Bindings.Clear, ns.Bindings)
			ns.Buttons:Release()
			ns.Doing("hiding the bar", ns.Bars.Hide, ns.Bars)
		end
		ns.Mouse:Release()
		ns.CVars:RestoreAll()
	end
	if ns.Options then
		ns.Options:Sync()
	end
end

-- Returns true when the change was applied right away, false when it waits for combat to end.
function ns.RequestRefresh()
	local ranNow = ns.RunOutOfCombat("refresh", ns.Refresh)
	if not ranNow then
		ns.Print("In combat; the change is applied when the fight ends.")
	end
	return ranNow
end

function ns.IsBuilt()
	return built
end

-- Called by the secure header (in combat too) each time it has pointed the buttons at their
-- slots, with the page they now show. The page is remembered for the next login; with the
-- regular action bars as the slots there is only one, and the saved page is kept for later.
function ns.OnPageShown(page)
	ns.Bars:OnPageChanged(page)
	-- A page shown for as long as a button is held is a visit, and nothing of it is remembered:
	-- the page to stay on is still the one the player was on, and that is where a reload or a
	-- logout with the button still down comes back to. (Up to 1.10.8 that was page 1, and the
	-- visit put page 1 in the settings.)
	if ns.Bindings.header:GetAttribute("fc-held-page") then
		return
	end
	if ns.Layout.GetPageCount() > 1 and ns.db.page ~= page then
		ns.db.page = page
		ns.Options:Sync()
	end
end

-- The top face button: Y, Triangle, or X on a Nintendo pad.
local MOUSE_INDEX = 6

-- Switches mouse mode on or off. Off, the button that was the mouse button becomes an ordinary
-- action slot: on each page it holds whatever the player drops on it. Which button that was is
-- remembered, and it is the mouse button again when the mode is switched back on, unless the
-- player has given it another job in between, or another button has the job by then.
function ns.SetMouseMode(on)
	local db = ns.db
	local Layout = ns.Layout
	db.mouseMode = on
	if on then
		local has = false
		for index = 1, 8 do
			has = has or Layout.IsCursorRole(db.roles[index])
		end
		if not has and db.roles[db.mouseIndex] == "action" then
			db.roles[db.mouseIndex] = Layout.CURSOR_ROLE
		end
	else
		for index = 8, 1, -1 do
			if Layout.IsCursorRole(db.roles[index]) then
				db.roles[index], db.mouseIndex = "action", index
			end
		end
		-- This setting does not reach the pointer the game brings out by itself. A player who wants
		-- no stick pointer at all is told where the switch for that one is.
		if db.gamePointer and ns.Mouse:IsAvailable() then
			ns.Print("Mouse mode is off. The game still brings its own pointer out when a window opens: to stop that too, untick \"The game may bring the pointer out\" on the Mouse mode page, or type /fc gamepointer off.")
		end
	end
	return ns.RequestRefresh()
end

-- The top face button is the mouse button for every setup, and FreeControl binds it, the way it
-- binds Interact. A new setup starts that way. One from an earlier version that has the mouse
-- button on no button at all is given it there, once, whatever the button was doing: up to 1.2
-- it was left to the player's own key binding, and 1.3.0 gave it the job only where it had none,
-- so a player whose Y did something else still had to find the menu entry. What the button was
-- is kept in db.mouseNews until the player has been told, so the chat line can say how to put it
-- back. After that the player's own choice stands, including taking the mouse button off again.
local MOUSE_STEP = 2 -- 1 was version 1.3.0's

local function GiveMouseButton(db)
	if db.mouseStep >= MOUSE_STEP then
		return
	end
	db.mouseStep = MOUSE_STEP
	if not db.mouseMode then
		return -- the player wants no mouse button
	end
	for index = 1, 8 do
		if ns.Layout.IsCursorRole(db.roles[index]) then
			return
		end
	end
	db.mouseNews = db.roles[MOUSE_INDEX]
	db.roles[MOUSE_INDEX] = ns.Layout.CURSOR_ROLE
end

ns.On("ADDON_LOADED", function(_, name)
	if name ~= ADDON then
		return
	end
	FreeControlDB = CopyDefaults(type(FreeControlDB) == "table" and FreeControlDB or {}, DEFAULTS)
	ns.db = FreeControlDB
	Sanitize(ns.db)
	GiveMouseButton(ns.db)
end)

-- Said at the first login at which FreeControl is in use, which need not be the one that made the change.
local function SayMouseNews()
	local was = ns.db.mouseNews
	if not was or not ns.Mouse:IsEnabled() then
		return
	end
	ns.db.mouseNews = nil
	local name = ns.Layout.GetButtonName(ns.Layout.SET_NONE, MOUSE_INDEX)
	local kind, command = ns.Layout.ParseRole(was)
	local before
	if kind == "cmd" then
		before = ("It was \"%s\" before: to put that back, click %s on the bar."):format(ns.Layout.GetCommandInfo(command), name)
	elseif kind == "action" then
		before = ("It was an action slot before, and what was in it is still there: to put that back, click %s on the bar."):format(name)
	else
		before = ("To give %s another job, click it on the bar."):format(name)
	end
	ns.Print(("New: %s is now the mouse button. Press it and the right stick steers a mouse pointer; %s. Press it again to put the pointer away. %s"):format(
		name, ns.Mouse:DescribeClicks(), before))
end

-- Said once, the first time a Druid logs in: more of their bar changes with the form than a
-- player coming from another class, or from an earlier version, would expect.
local function SayStanceNote()
	local db = ns.db
	if db.stanceNoteShown or db.stanceSet ~= "auto" then
		return
	end
	-- On automatic only a class whose forms replace the whole bar has more than one group.
	local groups = ns.Layout.GetStanceGroups()
	if #groups < 2 then
		return
	end
	db.stanceNoteShown = true
	ns.Print(("Druid: %s change with your form on page %d, so each form has its own buttons there. The %s set, the face buttons and the other pages stay the same in every form: put your shapeshifts there. Stance sets on the settings page (/fc) changes this."):format(
		ns.Layout.DescribeStanceGroups(groups), ns.Layout.GetStancePage(), ns.Layout.GetSetName(ns.Layout.SET_BOTH)))
end

ns.On("PLAYER_LOGIN", function()
	loginTime = GetTime()
	ns.Options:Create()
	ns.RunOutOfCombat("refresh", ns.Refresh)
	if ns.IsGamepadUI() and ns.db.enabled then
		ns.Print("Gamepad UI mode is on, so FreeControl is idle. Turn off Options > Gamepad > Enable Gamepad UI to use it.")
		return
	elseif not ns.db.enabled then
		return
	end
	if not ns.db.introShown then
		ns.db.introShown = true
		ns.db.mouseNews = nil -- these lines cover the mouse button
		ns.Print("Hold a trigger to switch sets and drop spells, items or macros onto any slot. /fc opens the settings; /fc unlock lets you drag the bar.")
		if ns.Mouse:IsAvailable() and ns.Mouse:GetBarButtonName() then
			ns.Print(("%s brings out a mouse pointer that the right stick steers; %s."):format(ns.Mouse:GetBarButtonName(), ns.Mouse:DescribeClicks()))
		end
	end
	SayMouseNews()
	ns.Layout.Prepare()
	SayStanceNote()
end)

-- Console variables are saved by the client on the way out, so the player's own values go back first.
ns.On("PLAYER_LOGOUT", function()
	ns.CVars:RestoreAll()
end)
