local _, ns = ...
local Layout = ns.Layout

-- Mouse mode: the game's own stick-driven mouse pointer, with a way to click.
--
-- The game keeps two things apart that a player thinks of as one:
--
--   * "cursor control": the right stick steers the mouse pointer instead of the camera;
--   * "free look": the controller is steering the camera, and the pointer is hidden. The game
--     goes into it by itself as soon as a stick is used.
--
-- Asking for cursor control while free look is still on leaves the pointer hidden. Version 1.2.0
-- did only that, so pressing the button while playing with the controller showed nothing. The
-- pointer is brought out here by ending free look first and asking for cursor control second,
-- and put away in the reverse order.
--
-- While the pointer is out the client treats a mouse button as two separate things:
--
--   * a click on the interface (windows, bags, menus) comes from the two buttons named by the
--     console variables GamePadCursorLeftClick and GamePadCursorRightClick, which the client
--     turns into real mouse clicks. They start as RT and RB, and RT is a FreeControl trigger;
--   * a click on the world (a mob, a corpse, a ground spell) goes through key bindings, to the
--     commands the real mouse buttons are bound to.
--
-- So for two buttons of the player's choice (the stick clicks unless changed) FreeControl sets
-- the variables (CVars.lua) and, while the pointer is out, binds the same buttons to those two
-- commands (the secure header in Bindings.lua, so that it works in a fight). The rest of the
-- time the buttons keep whatever the player bound them to.
--
-- The pointer comes out when the player presses the mouse button on the bar (Y unless changed;
-- FreeControl binds it, there is nothing to set up in the Key Bindings screen). The game also
-- brings it out and puts it away by itself (a window opens, a spell is aimed at the ground; the
-- character jumps). It raises no event for that, so its state is looked at once a frame and the
-- rest follows. Both ways of bringing it out can be switched off: the first with the mouse mode
-- setting, the second by telling the game not to (the gamePointer setting, CVars.lua), which
-- together leave the pointer to a real mouse.
--
-- The game's rule for windows takes the Esc key with it: where a window may bring the pointer
-- out, Esc brings it out and puts it away and does not open the game menu. With mouse mode on
-- that rule is therefore off unless the player asks for it (the windowPointer setting, also in
-- CVars.lua), and a window that opens leaves the pointer to the mouse button.
local Mouse = {}
ns.Mouse = Mouse

-- What the real left and right mouse buttons are bound to.
Mouse.COMMANDS = { "CAMERAORSELECTORMOVE", "TURNORACTION" }

local CVARS = { "GamePadCursorLeftClick", "GamePadCursorRightClick" }
local SETTINGS = { "clickLeft", "clickRight" }

-- How long the game is given to do what it was asked before that is called a failure.
local FOLLOW_TIME = 0.4

local watcher = CreateFrame("Frame")
watcher:Hide()
local wasOut = false

-- What has happened since login, for /fc status: a report of "it does not work" is only useful
-- with what the game itself said at the time.
local history = {
	presses = 0,     -- times the mouse button on the bar was pressed
	asked = 0,       -- times the pointer was asked for
	came = 0,        -- times the game then said it was out
	retried = 0,     -- times it took a second request
	refused = 0,     -- times the game never said so
	last = nil,      -- what the last request came to, in words
}
local request        -- the request the game has not answered yet: { time =, tries = }
local refusalSaid = false

-- This client has a stick pointer. FreeControl then looks after its two click buttons whoever
-- brings the pointer out, the game included: out of the box the left click is the right trigger.
function Mouse:IsAvailable()
	return SetGamePadCursorControl ~= nil and IsGamePadCursorControlEnabled ~= nil
end

-- Mouse mode is in use: there is a pointer, and the player has not switched the mode off. Off,
-- no button of FreeControl's brings the pointer out or puts it away, and the mouse button on the
-- bar is an ordinary action slot (ns.SetMouseMode in Core.lua).
function Mouse:IsEnabled()
	return self:IsAvailable() and ns.db.mouseMode
end

function Mouse:IsOut()
	return self:IsAvailable() and IsGamePadCursorControlEnabled() and true or false
end

-- What one of the game's yes-or-no functions answers, or nil when this client does not have it.
local function Ask(fn)
	if fn == nil then
		return nil
	end
	return fn() and true or false
end

local function AskForPointer()
	if SetGamePadFreeLook then
		ns.Doing("taking the camera off the stick", SetGamePadFreeLook, false)
	end
	ns.Doing("bringing the mouse pointer out", SetGamePadCursorControl, true)
end

-- The button FreeControl makes the left (side 1) or right (side 2) mouse button, or nil when that
-- side is left to the game. A trigger is never a click button: a held trigger has to stay one.
function Mouse:GetManagedKey(side)
	local db = ns.db
	local key = db[SETTINGS[side]]
	if key == "game" or key == db.modKeys[1] or key == db.modKeys[2] then
		return nil
	end
	return key
end

-- Name of the button that clicks for a side right now, whoever chose it, or nil if none does.
function Mouse:GetClickName(side)
	local key = GetCVar(CVARS[side])
	if not key or key == "" or key:upper() == "NONE" then
		return nil
	end
	return Layout.GetKeyName(key:upper())
end

-- "Left stick click is the left click and Right stick click is the right click"
function Mouse:DescribeClicks()
	local left, right = self:GetClickName(1), self:GetClickName(2)
	if left and right then
		return ("%s is the left click and %s is the right click"):format(left, right)
	elseif left then
		return left .. " is the left click, and no button is the right click"
	elseif right then
		return right .. " is the right click, and no button is the left click"
	end
	return "no button is set to click"
end

-- The no-trigger button on the bar that brings the pointer out, as a name, or nil.
function Mouse:GetBarButtonName()
	for index = 1, 8 do
		if Layout.IsCursorRole(ns.db.roles[index]) then
			return Layout.GetButtonName(Layout.SET_NONE, index)
		end
	end
	return nil
end

-- Asks the game for the pointer, and notes it down for the watcher to follow up.
local function Request()
	history.asked = history.asked + 1
	request = { time = GetTime(), tries = 1 }
	AskForPointer()
end

-- Brings the pointer out. Returns false when this client has none, or mouse mode is switched off.
function Mouse:BringOut()
	if not self:IsAvailable() then
		ns.Print("This client has no controller mouse pointer.")
		return false
	end
	if not self:IsEnabled() then
		ns.Print("Mouse mode is switched off. /fc mouse on switches it on again.")
		return false
	end
	Request()
	return true
end

-- Puts the pointer away. toCamera hands the right stick straight back to the camera, which is
-- right after a controller press and wrong for someone typing the command with a real mouse.
function Mouse:PutAway(toCamera)
	if not self:IsAvailable() then
		return false
	end
	request = nil
	ns.Doing("putting the mouse pointer away", SetGamePadCursorControl, false)
	if toCamera and SetGamePadFreeLook then
		ns.Doing("giving the stick back to the camera", SetGamePadFreeLook, true)
	end
	history.last = "put away"
	return true
end

-- For /fc mouse. Whoever types that may have a real mouse in hand, so the stick is not handed
-- back to the camera when the pointer is put away.
function Mouse:Toggle()
	if self:IsOut() then
		return self:PutAway(false)
	end
	return self:BringOut()
end

-- The mouse button was pressed: the one on the bar, or a button the player bound to it. This
-- is the second half of the press. The first, secure half (Bindings.lua) has just rebound the
-- click buttons, or left them alone because mouse mode is switched off, going by what the header
-- was last told. This half goes by the same answer and not by the setting itself: a setting
-- changed in a fight is applied when the fight ends, and until then the two halves must agree.
-- With mouse mode off a button still bound to it does nothing, and says nothing either.
function Mouse:OnButtonPressed()
	if not ns.Bindings:IsMouseButtonOn() then
		return
	end
	history.presses = history.presses + 1
	if self:IsOut() then
		self:PutAway(true)
	else
		Request()
	end
end

-- Keeps the world-click bindings in step with the pointer. Bindings can only be changed from here
-- outside combat; in a fight the mouse button on the bar changes them itself (it is secure), and
-- whatever is left over is put right when the fight ends.
local function SyncBindings()
	ns.RunOutOfCombat("mouse", function()
		if not (ns.IsActive() and ns.IsBuilt()) then
			return
		end
		local header = ns.Bindings.header
		local out = Mouse:IsOut()
		if (header:GetAttribute("fc-mouse") ~= nil) ~= out then
			header:SetAttribute("fc-mouse", out and 1 or nil)
			header:Execute([[ self:RunAttribute("fc-apply") ]])
		end
	end)
end

local function OnCursorChanged(out)
	ns.Buttons:SetMouseLit(out)
	SyncBindings()
	if out and not ns.db.mouseHintShown then
		ns.db.mouseHintShown = true
		-- With mouse mode off it was the game that brought it out, and no button puts it away.
		local away = "Jumping puts it away."
		if Mouse:IsEnabled() then
			away = ("Press %s again to put it away; jumping puts it away too."):format(Mouse:GetBarButtonName() or "the mouse button")
		end
		ns.Print(("Mouse pointer out. The right stick moves it; %s. %s"):format(Mouse:DescribeClicks(), away))
	end
end

-- Looks at whether the game did what the last request asked. A request that is not followed is
-- made once more, and after that it is said in chat (once) and kept for /fc status.
local function FollowRequest(out)
	if out then
		history.came = history.came + 1
		history.last = request.tries > 1 and "came out on the second request" or "came out"
		request = nil
	elseif GetTime() - request.time >= FOLLOW_TIME then
		if request.tries == 1 then
			request.tries, request.time = 2, GetTime()
			history.retried = history.retried + 1
			AskForPointer()
		else
			request = nil
			history.refused = history.refused + 1
			history.last = "the game did not bring it out"
			SyncBindings() -- the press bound the click buttons for a pointer that never came
			if not refusalSaid then
				refusalSaid = true
				ns.Print("The game did not bring the mouse pointer out. Type /fc status and send what it prints, so this can be fixed.")
			end
		end
	end
end

watcher:SetScript("OnUpdate", function()
	local out = Mouse:IsOut()
	if request then
		ns.Try(FollowRequest, out)
	end
	if out ~= wasOut then
		wasOut = out
		ns.Try(OnCursorChanged, out)
	end
end)

-- Out of combat, after the buttons and bindings have been set up.
function Mouse:Apply()
	if not self:IsAvailable() then
		return
	end
	wasOut = self:IsOut()
	ns.Buttons:SetMouseLit(wasOut)
	watcher:Show()
end

-- When FreeControl is switched off: the pointer is the game's own business again.
function Mouse:Release()
	self:StopWheel()
	watcher:Hide()
	wasOut = false
	request = nil
	ns.Buttons:SetMouseLit(false)
end

---------------------------------------------------------------------------
-- The mouse wheel
---------------------------------------------------------------------------
-- Where the player asks for it (the wheelTriggers setting, off unless ticked), the two triggers
-- are the wheel while the pointer is out: the left one turns it up, the right one down. The
-- secure header binds them to two buttons for it (Bindings.lua). A map is zoomed with the wheel
-- and so are the game's lists, and a controller has none. Contributed by apoguita.
--
-- An addon cannot turn the real wheel. What the wheel does is one of two things, and both can be
-- done directly: over a window that listens to it (the map, a list, the chat), the window's own
-- wheel handler is run, with the frame the pointer is on found the way the game finds it, going
-- up from what is under the pointer to the first frame that has such a handler; over the world,
-- the camera is zoomed, which is what the wheel is bound to out of the box.
local REPEAT_DELAY, REPEAT_RATE = 0.35, 0.09

-- The frame under the pointer that takes the wheel, or nil.
local function WheelFrame()
	local frame
	if GetMouseFoci then
		local foci = GetMouseFoci()
		frame = type(foci) == "table" and foci[1] or nil
	end
	while frame and frame ~= WorldFrame do
		if frame.IsForbidden and frame:IsForbidden() then
			return nil
		end
		if frame.HasScript and frame:HasScript("OnMouseWheel") and frame:GetScript("OnMouseWheel") then
			return frame
		end
		frame = frame.GetParent and frame:GetParent() or nil
	end
	return nil
end

-- One notch of the wheel: up for a direction above zero, down for one below.
function Mouse:TurnWheel(direction)
	local frame = WheelFrame()
	if frame then
		frame:GetScript("OnMouseWheel")(frame, direction)
	elseif direction > 0 then
		CameraZoomIn(1)
	else
		CameraZoomOut(1)
	end
end

local wheel = CreateFrame("Frame")
wheel:Hide()
local turning, turnAt

wheel:SetScript("OnUpdate", function()
	-- The pointer was put away with the trigger still held: the trigger is a trigger again.
	if not turning or not Mouse:IsOut() then
		Mouse:StopWheel()
	elseif GetTime() >= turnAt then
		turnAt = GetTime() + REPEAT_RATE
		ns.Try(Mouse.TurnWheel, Mouse, turning)
	end
end)

-- A trigger pressed while the pointer is out: one notch now, and more while it is held.
function Mouse:StartWheel(direction)
	turning, turnAt = direction, GetTime() + REPEAT_DELAY
	wheel:Show()
	self:TurnWheel(direction)
end

function Mouse:StopWheel()
	turning = nil
	wheel:Hide()
end

local function YesNo(value)
	if value == nil then
		return "this client does not say"
	end
	return value and "yes" or "no"
end

-- What the Esc key, and the Game menu job with it, would do at this moment with no window open,
-- in words. The game's handlers for the key ask this same function first: where it says the
-- pointer may be brought out, they bring it out, and at the end of the line, where it says the
-- pointer may be put away, they put it away; only a press that neither takes opens the game menu
-- (Blizzard_Game/Shared/Game.lua). It is here so that a report of "Esc does not open the menu"
-- comes with the game's own answer.
function Mouse:DescribeEsc()
	if CanAutoSetGamePadCursorControl == nil then
		return "this client does not say"
	elseif CanAutoSetGamePadCursorControl(true) then
		return "bring the pointer out, and not open the game menu"
	elseif CanAutoSetGamePadCursorControl(false) then
		return "put the pointer away, and not open the game menu"
	end
	return "open the game menu"
end

-- For /fc status: what the game says about its pointer right now, and what happened to the
-- requests made since login.
function Mouse:Describe()
	local lines = {}
	if not self:IsAvailable() then
		lines[1] = "This client has no controller mouse pointer."
		return lines
	end
	if not self:IsEnabled() then
		lines[#lines + 1] = "Mouse mode is switched off: no button of FreeControl's brings the pointer out. The two click buttons are still looked after, for when the game brings it out itself."
	end
	if not ns.db.gamePointer then
		lines[#lines + 1] = "The game is told not to bring the pointer out by itself (GamePadCursorAutoEnable and GamePadCursorForTargeting are set to 0)."
	elseif self:IsEnabled() and not ns.db.windowPointer then
		lines[#lines + 1] = "With mouse mode on, the game is told not to bring the pointer out when a window opens or Esc is pressed (GamePadCursorAutoEnable is set to 0), so that Esc opens the game menu."
	elseif self:IsEnabled() then
		lines[#lines + 1] = "The game's own rule for windows and the Esc key is asked for: where it applies, a window that opens brings the pointer out, and so does Esc, which does not open the game menu then."
	end
	lines[#lines + 1] = ("With no window open, the game says the Esc key would now: %s."):format(Mouse:DescribeEsc())
	if ns.db.wheelTriggers then
		lines[#lines + 1] = "While the pointer is out the two triggers turn the mouse wheel."
	end
	lines[#lines + 1] = ("The game says: stick steers the pointer: %s. Controller steers the camera: %s. Using the controller: %s. Using the mouse: %s."):format(
		YesNo(self:IsOut()), YesNo(Ask(IsGamePadFreelookEnabled)), YesNo(Ask(IsUsingGamepad)), YesNo(Ask(IsUsingMouse)))
	lines[#lines + 1] = ("Since login: mouse button pressed %d times, pointer asked for %d times, came out %d, needed a second request %d, never came %d. Last: %s."):format(
		history.presses, history.asked, history.came, history.retried, history.refused, history.last or "nothing yet")
	local settings = {}
	for _, name in ipairs({ "GamePadCursorAutoEnable", "GamePadCursorForTargeting", "GamePadCursorAutoDisableSticks", "GamePadCursorAutoDisableJump", "GamePadCursorCentering", "GamePadCursorCenteredEmulation" }) do
		settings[#settings + 1] = ("%s = %s"):format(name, tostring(GetCVar(name)))
	end
	lines[#lines + 1] = "The game's own pointer settings: " .. table.concat(settings, ", ")
	return lines
end

-- For the tests.
function Mouse:GetHistory()
	return history
end
