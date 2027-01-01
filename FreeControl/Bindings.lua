local _, ns = ...
local Layout = ns.Layout

-- Turns controller presses into button clicks, and decides which slot each button shows.
--
-- The eight slot keys (D-pad and face buttons) are bound to whichever set is selected by the
-- triggers. The triggers are ordinary bindable buttons here, not Shift/Ctrl stand-ins, so holding
-- one changes nothing else in the game. Because the selection has to change in the middle of a
-- fight, the rebinding is done by a secure header in the restricted environment; this file's
-- normal Lua only hands it its settings, out of combat.
--
-- The same header points every button at its slot, for the same reason: the page can be turned
-- and the stance can change in a fight, and only secure code may give a button another action then.
local Bindings = {}
ns.Bindings = Bindings

-- Restricted snippet, self = header. Works out the set that is up (from the two trigger flags
-- while the triggers are held, from fc-locked-set where the player has them lock), points the
-- slot keys at that set, and resizes the sets so that one stands out.
--   fc-kind-<set>-<i>    "click" (press a button: that set's key button, or the button of one of
--                        FreeControl's own jobs), "cmd" (run a game command) or nil
--   fc-target-<set>-<i>  the button's name, or the command
-- A slot with no kind is unbound, which hands the key back to the player's own key binding.
--
-- Mouse mode (Mouse.lua) rides on the same snippet. While fc-mouse is set, the two click buttons
-- are bound to the commands the real mouse buttons run, so they click the world as well:
--   fc-click-<side>      the button, or nil when that click is left to the game
--   fc-clickcmd-<side>   the command
--   fc-clickslot-<side>  set when the button is also one of the eight slot keys, which the loop
--                        above has just bound and which is therefore not to be cleared
--
-- With the player's leave (fc-wheel) the two triggers turn the mouse wheel while the pointer is
-- out, and are triggers again when it is away:
--   fc-trigger-<side>    the trigger's key
local APPLY = [=[
	local left, right = self:GetAttribute("fc-l"), self:GetAttribute("fc-r")
	local set = 0
	if self:GetAttribute("fc-lock-sets") then
		set = self:GetAttribute("fc-locked-set") or 0
	elseif left and right then
		set = 3
	elseif left then
		set = 1
	elseif right then
		set = 2
	end

	if self:GetAttribute("fc-enabled") then
		for i = 1, 8 do
			local key = self:GetAttribute("fc-key-" .. i)
			local kind = self:GetAttribute("fc-kind-" .. set .. "-" .. i)
			local target = self:GetAttribute("fc-target-" .. set .. "-" .. i)
			if kind == "click" then
				self:SetBindingClick(true, key, target, "LeftButton")
			elseif kind == "cmd" then
				self:SetBinding(true, key, target)
			else
				self:ClearBinding(key)
			end
		end

		local mouse = self:GetAttribute("fc-mouse")
		if self:GetAttribute("fc-wheel") then
			for side = 1, 2 do
				local key = self:GetAttribute("fc-trigger-" .. side)
				if key then
					self:SetBindingClick(true, key, (mouse and "FreeControlWheel" or "FreeControlTrigger") .. side, "LeftButton")
				end
			end
		end
		for side = 1, 2 do
			local key = self:GetAttribute("fc-click-" .. side)
			if key then
				if mouse then
					self:SetBinding(true, key, self:GetAttribute("fc-clickcmd-" .. side))
				elseif not self:GetAttribute("fc-clickslot-" .. side) then
					self:ClearBinding(key)
				end
			end
		end
	end

	local grown = self:GetAttribute("fc-scale-active")
	local faded = self:GetAttribute("fc-alpha-inactive")
	for id = 0, 3 do
		local frame = self:GetFrameRef("fc-set" .. id)
		if id == set then
			frame:SetScale(grown)
			frame:SetAlpha(1)
		else
			frame:SetScale(1)
			frame:SetAlpha(faded)
		end
	end

	self:SetAttribute("fc-set", set)
	self:CallMethod("FreeControl_OnSet", set)
]=]

-- Restricted snippet, self = one of the two trigger buttons. It is clicked on press and again on
-- release, and records which of the two it is on the header.
--
-- That is all there is to it while a set is up for as long as its trigger is held, which is how
-- the bar works unless the player chose otherwise. With the triggers set to lock (fc-lock-sets;
-- contributed by apoguita) a press puts its set up and leaves it up, and a press of the same
-- trigger again takes it down: LT for the left set, RT for the right, and the second of the two
-- pressed while the first is still down for the set of both. For that last one the set to
-- compare with is the one that was up before the first of the two was pressed, since the first
-- press has already put a set of its own up.
local TRIGGER_ONCLICK = [=[
	local header = self:GetFrameRef("fc-header")
	local flag = self:GetAttribute("fc-flag")
	if not header:GetAttribute("fc-lock-sets") then
		if down then
			header:SetAttribute(flag, 1)
		else
			header:SetAttribute(flag, nil)
		end
		header:RunAttribute("fc-apply")
		return
	end
	if not down then
		header:SetAttribute(flag, nil)
		return
	end
	local before = header:GetAttribute("fc-locked-set")
	header:SetAttribute(flag, 1)
	local set = self:GetAttribute("fc-side")
	if header:GetAttribute("fc-l") and header:GetAttribute("fc-r") then
		set = 3
		before = header:GetAttribute("fc-before-triggers")
	else
		header:SetAttribute("fc-before-triggers", before)
	end
	if before == set then
		header:SetAttribute("fc-locked-set", nil)
	else
		header:SetAttribute("fc-locked-set", set)
	end
	header:RunAttribute("fc-apply")
]=]

-- Restricted snippet, self = the button of the job "Back to the no-trigger set". With the
-- triggers locking, it takes down whichever set is up; with the triggers held it has nothing to do.
local RELEASE_ONCLICK = [=[
	if not down then
		return
	end
	local header = self:GetFrameRef("fc-header")
	if header:GetAttribute("fc-enabled") and header:GetAttribute("fc-lock-sets") and header:GetAttribute("fc-locked-set") then
		header:SetAttribute("fc-locked-set", nil)
		header:SetAttribute("fc-before-triggers", nil)
		header:RunAttribute("fc-apply")
	end
]=]

-- Restricted snippet, run before the click of one of the four party buttons (contributed by
-- apoguita); self = the button, control = the header. The button is a secure action button that
-- targets its "unit", and this says which unit that is: the party member the press moves to. It
-- is worked out on the press, which is also when the button acts. A place nobody is in is
-- skipped; with no party at all the unit is cleared and the click targets nothing.
--   fc-move    on the button: "Next", "Prev", "First" or "Last"
--   fc-party   on the header: the member picked last (1 to 4), shared by the four buttons
-- Next and previous go on from that member, not from the target: this code cannot ask who the
-- target is.
local PARTY_ONCLICK = [=[
	if not down then
		return
	end
	local move = self:GetAttribute("fc-move")
	local at = control:GetAttribute("fc-party") or 0
	if move == "Prev" and at < 1 then
		at = 1
	end
	local found
	for step = 1, 4 do
		local index
		if move == "First" then
			index = step
		elseif move == "Last" then
			index = 5 - step
		elseif move == "Next" then
			index = (at + step - 1) % 4 + 1
		else
			index = (at - step - 1) % 4 + 1
		end
		if not found and UnitExists("party" .. index) then
			found = index
		end
	end
	if found then
		control:SetAttribute("fc-party", found)
		self:SetAttribute("unit", "party" .. found)
	else
		self:SetAttribute("unit", nil)
	end
]=]

-- Restricted snippet, self = the mouse button. Like a trigger it is clicked on press and again on
-- release; only the press counts. It flips mouse mode on the header, which rebinds the click
-- buttons. Bringing the pointer out is ordinary code and follows in the button's PostClick.
-- With mouse mode switched off in the settings (fc-mouse-on, see TellMouseMode) a button still
-- bound to it does nothing.
local MOUSE_ONCLICK = [=[
	if not down then
		return
	end
	local header = self:GetFrameRef("fc-header")
	if not header:GetAttribute("fc-mouse-on") then
		return
	end
	if header:GetAttribute("fc-mouse") then
		header:SetAttribute("fc-mouse", nil)
	else
		header:SetAttribute("fc-mouse", 1)
	end
	header:RunAttribute("fc-apply")
]=]

-- Restricted snippet, self = header. Points every action button, and the key button over it, at
-- the slot it shows now: its slot on the page being shown or, on the stance page while a stance
-- bar is up, the stance's own. It runs when the page changes, when the stance does, and after
-- Buttons:Assign has handed over new settings; the first two happen in the middle of a fight.
--   fc-page, fc-pages          the page shown, and how many there are
--   state-fc-stance            the stance bar that is up, 0 for none: kept by a state driver
--   fc-stance-page             the one page whose buttons change with the stance
--   fc-slot-<page>-<set>-<i>   a button's slot on each page; none for one that is not a slot
--   fc-store-<set>-<i>         "pad" or "bar" for a button that changes with the stance
--   fc-offset-<set>-<i>        how far into a stance's slots of that kind it sits
--   fc-pad-<stance>            where each stance's slots of the two kinds begin
--   fc-bar-<stance>
--   fc-keep-<stance>-<set>-<i> the slot the button shows in that stance (0: in none) instead of
--                              its own there: one that holds a stance or form the player put on
--                              the button elsewhere, where this stance has nothing of its own
-- The pictures follow "action" (native) or "fc-face" (per character). Nothing here asks the
-- game anything: what is in a slot is looked at by ordinary code, out of combat, which hands
-- over the answer as fc-keep.
local ASSIGN = [=[
	local page = self:GetAttribute("fc-page") or 1
	local stance = tonumber(self:GetAttribute("state-fc-stance")) or 0
	local changing = page == self:GetAttribute("fc-stance-page")
	for set = 0, 3 do
		for i = 1, 8 do
			local id = set .. "-" .. i
			local slot = changing and self:GetAttribute("fc-keep-" .. stance .. "-" .. id)
			local store = not slot and changing and stance > 0 and self:GetAttribute("fc-store-" .. id)
			if store then
				local first = self:GetAttribute("fc-" .. store .. "-" .. stance)
				if first then
					slot = first + self:GetAttribute("fc-offset-" .. id)
				end
			end
			if not slot then
				slot = self:GetAttribute("fc-slot-" .. page .. "-" .. id)
			end
			local button = self:GetFrameRef("fc-button-" .. id)
			local key = self:GetFrameRef("fc-key-" .. id)
			if set == 0 and i > 4 then
				local face = type(slot) == "string" and slot or nil
				local kind = "action"
				if face then
					slot = nil
					kind = self:GetAttribute("fc-type-" .. face)
				end
				for n = 1, 2 do
					local frame = n == 1 and button or key
					local old = frame:GetAttribute("type")
					if old ~= kind then
						if old then frame:SetAttribute(old, nil) end
						frame:SetAttribute("type", kind)
					end
					if face and kind then
						local value = self:GetAttribute("fc-value-" .. face)
						if frame:GetAttribute(kind) ~= value then frame:SetAttribute(kind, value) end
					end
					if frame:GetAttribute("fc-face") ~= face then frame:SetAttribute("fc-face", face) end
				end
			end
			if button:GetAttribute("action") ~= slot then
				button:SetAttribute("action", slot)
			end
			if key:GetAttribute("action") ~= slot then
				key:SetAttribute("action", slot)
			end
		end
	end
	self:CallMethod("FreeControl_OnPage", page)
]=]

-- Restricted snippet, self = one of the two page buttons. Like the triggers it is clicked on
-- press and again on release, by the mouse or by a key bound to it; only the press counts.
-- Past the last page comes the first again, as in the Gamepad UI. With nothing to turn (the
-- regular action bars are the slots, or the player switched pages off) the page stays as it is,
-- which need not be the first.
local PAGE_ONCLICK = [=[
	if not down then
		return
	end
	local header = self:GetFrameRef("fc-header")
	local pages = header:GetAttribute("fc-pages") or 1
	if pages < 2 or not header:GetAttribute("fc-enabled") or header:GetAttribute("fc-held-page") then
		return
	end
	local page = (header:GetAttribute("fc-page") or 1) + self:GetAttribute("fc-step")
	if page > pages then
		page = 1
	elseif page < 1 then
		page = pages
	end
	header:SetAttribute("fc-page", page)
	header:RunAttribute("fc-assign")
]=]

-- Restricted snippet, self = one of the two buttons that show a page for as long as they are
-- held. Last press wins. Releasing either button leaves the other one up if it is still held.
-- With the last of them let go the bar is back on the page it was on when the first went down
-- (fc-home-page): the page the player is on to stay, whichever of the three that is.
--
-- Up to 1.10.8 a release went back to page 1, always. The author, about to keep one talent
-- spec's spells on page 1 and the other's on page 3, with page 2 for what both reach for: "if
-- im on page 3, hold for page 2 should return to page 3, not page 1 ... either can use page 2
-- as a middle place".
--
-- Ignore stray releases (including one after disabling and re-enabling the bar).
local HOLD_PAGE_ONCLICK = [=[
	local header = self:GetFrameRef("fc-header")
	local page = self:GetAttribute("fc-hold")
	if not header:GetAttribute("fc-enabled") or page > (header:GetAttribute("fc-pages") or 1) then
		return
	end
	local flag = "fc-held-" .. page
	if down then
		if header:GetAttribute(flag) then return end
		header:SetAttribute(flag, 1)
		if not header:GetAttribute("fc-held-page") then
			header:SetAttribute("fc-home-page", header:GetAttribute("fc-page") or 1)
		end
	else
		if not header:GetAttribute(flag) then return end
		header:SetAttribute(flag, nil)
		local other = page == 2 and 3 or 2
		page = header:GetAttribute("fc-held-" .. other) and other or nil
	end
	header:SetAttribute("fc-held-page", page)
	header:SetAttribute("fc-page", page or header:GetAttribute("fc-home-page") or 1)
	if not page then
		header:SetAttribute("fc-home-page", nil)
	end
	header:RunAttribute("fc-assign")
]=]

function Bindings:ClearPageHolds()
	self.header:SetAttribute("fc-held-2", nil)
	self.header:SetAttribute("fc-held-3", nil)
	self.header:SetAttribute("fc-held-page", nil)
	self.header:SetAttribute("fc-home-page", nil)
end

-- What the page buttons are called in the Key Bindings screen (Bindings.xml lists them).
Bindings.PAGE_COMMANDS = {}
-- The mouse button as a binding of the player's own, for a button other than the eight on the
-- bar; not listed in the Key Bindings screen, offered on the Other buttons page.
Bindings.MOUSE_COMMAND = "CLICK FreeControlMouse:LeftButton"
_G["BINDING_NAME_" .. Bindings.MOUSE_COMMAND] = "FreeControl: mouse pointer on / off"

-- FreeControl's own jobs (Layout.OWN_JOBS) as key bindings of the player's own, for a bumper, a
-- paddle or a combination: [the name a role is saved under] = the click on the job's button.
-- The page jobs are among them, under the names the Key Bindings screen lists them by.
-- The rest are in no list of the game's: the Other buttons page offers them.
Bindings.OWN_COMMANDS = {}
local IS_OWN_COMMAND = { [Bindings.MOUSE_COMMAND] = true }
for _, job in ipairs(Layout.OWN_JOBS) do
	local command = ("CLICK %s:LeftButton"):format(job[4])
	Bindings.OWN_COMMANDS[job[1]] = command
	IS_OWN_COMMAND[command] = true
	_G["BINDING_NAME_" .. command] = "FreeControl: " .. job[2]:lower()
end
for _, job in ipairs(Layout.PAGE_JOBS) do
	Bindings.PAGE_COMMANDS[job[5]] = Bindings.OWN_COMMANDS[job[1]]
end

-- True for a command that clicks one of FreeControl's own buttons.
function Bindings:IsOwnCommand(command)
	return IS_OWN_COMMAND[command] == true
end

-- Says yes to a question the game is asking about a group (contributed by apoguita). There are
-- two, each a dialog of the game's with an Accept button: an invitation to a group
-- (PARTY_INVITE), and, for the one who leads, somebody asking to join or a member suggesting
-- someone (GROUP_INVITE_CONFIRMATION). The job presses that button the way a click would,
-- through the game's own function for it, so whatever the dialog does on Accept is done. With
-- neither on screen it does nothing, and no other dialog is ever answered by it.
local GROUP_QUESTIONS = { "PARTY_INVITE", "GROUP_INVITE_CONFIRMATION" }

function Bindings:AcceptGroup()
	if not (StaticPopup_FindVisible and StaticPopup_OnClick) then
		return false
	end
	for _, which in ipairs(GROUP_QUESTIONS) do
		local dialog = StaticPopup_FindVisible(which)
		if dialog then
			StaticPopup_OnClick(dialog, 1)
			return true
		end
	end
	return false
end

-- Leaves the party, by the call the game's own menu makes for "Leave Party"
-- (Blizzard_UnitPopupShared). Now and then the game asks first, in a dialog of its own.
function Bindings:LeaveParty()
	if not (C_PartyInfo and C_PartyInfo.LeaveParty) then
		return false
	end
	C_PartyInfo.LeaveParty()
	return true
end

-- Answers a roll for loot (contributed by apoguita): `kind` is 1 for Need, 2 for Greed, 0 for
-- Pass, as the game numbers them. With several items being rolled for it answers them one at a
-- press, in the order the game lists them, and says in chat which item each answer was for.
--
-- An item that binds when picked up is not rolled for at once: the game asks first, in a dialog
-- (CONFIRM_LOOT_ROLL). That dialog is worked with a pointer, so the same job pressed again is
-- its Accept; another of the three pressed instead takes the question back and gives that
-- answer. Nothing is confirmed that the player did not press for twice.
local ROLL_NAMES = { [0] = "Pass", [1] = "Need", [2] = "Greed" }
local rolled = {}  -- [roll] = true for the rolls answered here that are still going
local asked        -- the roll the game may be asking about: { id =, kind = }

-- What the game calls the item, for the chat line. In a fight it may not say.
local function RollItem(roll)
	local link = GetLootRollItemLink and GetLootRollItemLink(roll)
	if link and not ns.IsSealed(link) then
		return link
	end
	return "the item"
end

-- The game's own windows for the rolls, by roll, for the ones on screen: nil when none is found
-- (another interface's windows, or none up yet).
local function RollWindows()
	local found
	for index = 1, NUM_GROUP_LOOT_FRAMES or 4 do
		local frame = _G["GroupLootFrame" .. index]
		local roll = frame and frame:IsShown() and frame.rollID
		if roll and not ns.IsSealed(roll) then
			found = found or {}
			found[roll] = frame
		end
	end
	return found
end

-- The roll the next press answers: the first still going that was not answered here. The game
-- takes a roll's window away once it has been answered, by a click as well, so where its windows
-- can be seen a roll without one is passed over. The rolls that have ended are forgotten.
function Bindings:NextRoll()
	local windows = RollWindows()
	local going, roll = {}, nil
	for _, id in ipairs(GetActiveLootRollIDs() or {}) do
		going[id] = true
		if not roll and not rolled[id] and (not windows or windows[id]) then
			roll = id
		end
	end
	for id in pairs(rolled) do
		if not going[id] then
			rolled[id] = nil
		end
	end
	return roll
end

function Bindings:RollOnLoot(kind)
	if not (GetActiveLootRollIDs and GetLootRollItemInfo and RollOnLoot) then
		return false
	end
	local dialog = StaticPopup_FindVisible and StaticPopup_FindVisible("CONFIRM_LOOT_ROLL")
	if dialog and asked then
		if asked.kind == kind then
			StaticPopup_OnClick(dialog, 1)
			asked = nil
		else
			StaticPopup_Hide("CONFIRM_LOOT_ROLL")
			asked.kind = kind
			RollOnLoot(asked.id, kind)
			ns.Print(("%s instead: %s"):format(ROLL_NAMES[kind], RollItem(asked.id)))
		end
		return true
	end
	local roll = self:NextRoll()
	if not roll then
		ns.Print("No item is being rolled for.")
		return false
	end
	-- Need and Greed are not open to everyone for every item. What the game seals in a fight is
	-- taken as allowed: it refuses the roll itself if it is not.
	local _, _, _, _, _, canNeed, canGreed = GetLootRollItemInfo(roll)
	local allowed = canGreed
	if kind == 1 then
		allowed = canNeed
	end
	if kind ~= 0 and not ns.IsSealed(allowed) and not allowed then
		ns.Print(("You cannot roll %s on %s."):format(ROLL_NAMES[kind], RollItem(roll)))
		return false
	end
	RollOnLoot(roll, kind)
	rolled[roll] = true
	asked = { id = roll, kind = kind }
	ns.Print(("%s: %s"):format(ROLL_NAMES[kind], RollItem(roll)))
	return true
end

-- Out of combat. Needs the set frames and the buttons to exist.
function Bindings:Create()
	local header = CreateFrame("Frame", "FreeControlHeader", UIParent, "SecureHandlerStateTemplate")
	self.header = header
	header:SetAttribute("fc-apply", APPLY)
	header:SetAttribute("fc-assign", ASSIGN)
	-- The stance bar that is up changed: the state driver registered by Buttons:Assign said so.
	header:SetAttribute("_onstate-fc-stance", [[ self:RunAttribute("fc-assign") ]])
	for _, set in ipairs(Layout.SETS) do
		header:SetFrameRef("fc-set" .. set, ns.Bars.sets[set])
		for index = 1, 8 do
			local id = set .. "-" .. index
			header:SetFrameRef("fc-button-" .. id, ns.Buttons.action[set][index])
			header:SetFrameRef("fc-key-" .. id, ns.Buttons.proxy[set][index])
		end
	end

	-- Called from the snippets above for the parts that are not protected (glow, labels, badges,
	-- the page number).
	function header:FreeControl_OnSet(set)
		ns.Doing("following the triggers", ns.Bars.OnSetChanged, ns.Bars, set)
	end
	function header:FreeControl_OnPage(page)
		ns.Doing("following a change of page or stance", ns.OnPageShown, page)
	end

	-- The two page buttons in the middle of the bar. Bars.lua made them and gave them their
	-- looks; what a click does is decided here, in secure code, so a page can be changed in a fight.
	self.pageButtons = {}
	for step, button in pairs(ns.Bars.pageButtons) do
		button:RegisterForClicks("AnyDown", "AnyUp")
		button:SetAttribute("fc-step", step)
		button:SetFrameRef("fc-header", header)
		button:SetAttribute("_onclick", PAGE_ONCLICK)
		self.pageButtons[step] = button
	end
	for _, job in ipairs(Layout.PAGE_JOBS) do
		if job[6] then
			local hold = CreateFrame("Button", job[4], header, "SecureHandlerClickTemplate")
			hold:RegisterForClicks("AnyDown", "AnyUp")
			hold:SetFrameRef("fc-header", header)
			hold:SetAttribute("fc-hold", job[6])
			hold:SetAttribute("_onclick", HOLD_PAGE_ONCLICK)
		end
	end

	self.triggers = {}
	for side, flag in ipairs({ "fc-l", "fc-r" }) do
		local trigger = CreateFrame("Button", "FreeControlTrigger" .. side, header, "SecureHandlerClickTemplate")
		trigger:RegisterForClicks("AnyDown", "AnyUp")
		trigger:SetAttribute("fc-flag", flag)
		trigger:SetAttribute("fc-side", side)
		trigger:SetFrameRef("fc-header", header)
		trigger:SetAttribute("_onclick", TRIGGER_ONCLICK)
		self.triggers[side] = trigger
	end
	self:CreateJobButtons(header)

	-- What the mouse button on the bar (Y unless changed) is bound to. Ordinary code cannot rebind
	-- anything in a fight; this can. It is registered for the press and the release exactly as
	-- the triggers are, and acts on the press only: 1.2.0 asked for presses alone, which no
	-- other button here does.
	local mouse = CreateFrame("Button", "FreeControlMouse", header, "SecureHandlerClickTemplate")
	mouse:RegisterForClicks("AnyDown", "AnyUp")
	mouse:SetFrameRef("fc-header", header)
	mouse:SetAttribute("_onclick", MOUSE_ONCLICK)
	-- Runs after the snippet whether or not it got through, so the pointer never depends on it.
	mouse:SetScript("PostClick", function(_, _, down)
		if down then
			ns.Try(ns.Mouse.OnButtonPressed, ns.Mouse)
		end
	end)
	self.mouse = mouse
end

-- Whether a press of the mouse button counts: mouse mode is in use. Both halves of a press go by
-- this one answer, the secure snippet above and Mouse:OnButtonPressed, so they cannot disagree
-- while a change of the setting waits for a fight to end. Out of combat.
local function TellMouseMode(header)
	header:SetAttribute("fc-mouse-on", ns.Mouse:IsEnabled() or nil)
end

function Bindings:IsMouseButtonOn()
	return self.header:GetAttribute("fc-mouse-on") ~= nil
end

-- The buttons of FreeControl's own jobs (Layout.OWN_JOBS; the page arrows are Bars.lua's). A
-- key bound to one, by the secure header for a button on the bar or by the player for any other,
-- clicks it on the press and again on the release, and each acts on the press.
function Bindings:CreateJobButtons(header)
	local release = CreateFrame("Button", Layout.RELEASE_JOB[4], header, "SecureHandlerClickTemplate")
	release:RegisterForClicks("AnyDown", "AnyUp")
	release:SetFrameRef("fc-header", header)
	release:SetAttribute("_onclick", RELEASE_ONCLICK)

	-- The four party buttons. Each targets the unit the snippet gives it just before the click.
	for _, job in ipairs(Layout.PARTY_JOBS) do
		local party = CreateFrame("Button", job[4], header, "SecureActionButtonTemplate")
		party:RegisterForClicks("AnyDown", "AnyUp")
		party:SetAttribute("useOnKeyDown", true)
		party:SetAttribute("type", "target")
		party:SetAttribute("fc-move", job[5])
		header:WrapScript(party, "OnClick", PARTY_ONCLICK)
	end

	-- Grouping up. Inviting and asking to join are the game's own chat commands, which take the
	-- target when they are given no name; a secure button runs them in a fight too, where
	-- ordinary code may not be told who the target is. The menu is the game's own for the
	-- target, opened where the pointer is, and since a menu is worked with a pointer it brings
	-- the controller's out (with mouse mode on; a real mouse needs nothing). Leaving and saying
	-- yes are ordinary buttons: neither is anything an addon needs leave for.
	local macros = { Invite = "/invite", Request = "/requestinvite" }
	for _, job in ipairs(Layout.GROUP_JOBS) do
		local what = job[5]
		local secure = macros[what] ~= nil or what == "Menu"
		local button = CreateFrame("Button", job[4], header, secure and "SecureActionButtonTemplate" or nil)
		button:RegisterForClicks("AnyDown", "AnyUp")
		if macros[what] then
			button:SetAttribute("useOnKeyDown", true)
			button:SetAttribute("type", "macro")
			button:SetAttribute("macrotext", macros[what])
		elseif what == "Menu" then
			button:SetAttribute("useOnKeyDown", true)
			button:SetAttribute("type", "togglemenu")
			button:SetAttribute("unit", "target")
			button:SetScript("PostClick", function(_, _, down)
				-- With nobody targeted there is no menu. (In a fight the answer may be sealed, which
				-- cannot be compared with anything: sealed means there is someone.)
				local target = UnitGUID("target")
				local someone = ns.IsSealed(target) or target ~= nil
				if down and someone and ns.Mouse:IsEnabled() and not ns.Mouse:IsOut() then
					ns.Try(ns.Mouse.BringOut, ns.Mouse)
				end
			end)
		else
			local act = what == "Accept" and self.AcceptGroup or self.LeaveParty
			button:SetScript("OnClick", function(_, _, down)
				if down then
					ns.Try(act, self)
				end
			end)
		end
	end

	-- Need, Greed and Pass: ordinary buttons, each answering a roll for loot on its press.
	for _, job in ipairs(Layout.LOOT_JOBS) do
		local button = CreateFrame("Button", job[4], header)
		button:RegisterForClicks("AnyDown", "AnyUp")
		button:SetScript("OnClick", function(_, _, down)
			if down then
				ns.Try(self.RollOnLoot, self, job[5])
			end
		end)
	end

	-- The mouse wheel, up (1) and down (2): what the triggers click while the pointer is out,
	-- where the player asked for that. The press turns the wheel one notch and, held, goes on
	-- turning it (Mouse.lua).
	for side = 1, 2 do
		local wheel = CreateFrame("Button", "FreeControlWheel" .. side, header)
		wheel:RegisterForClicks("AnyDown", "AnyUp")
		wheel:SetScript("OnClick", function(_, _, down)
			if down then
				ns.Try(ns.Mouse.StartWheel, ns.Mouse, side == 1 and 1 or -1)
			else
				ns.Mouse:StopWheel()
			end
		end)
	end
end

-- What the button `index` of a set is bound to: "click" and a button's name (the set's key
-- button for a slot, the job's own button for one of FreeControl's jobs), "cmd" and a game
-- command, or nothing for a button that is left to the player's own key bindings.
function Bindings:GetRoleBinding(set, index)
	local kind, command = Layout.ParseRole(Layout.GetRole(set, index))
	if kind == "action" then
		return "click", ns.Buttons.proxy[set][index]:GetName()
	elseif kind ~= "cmd" then
		return nil
	elseif command == Layout.CURSOR_COMMAND then
		-- Not a game command. Without a pointer in this client the button is left alone.
		-- (With mouse mode switched off no button has this role: ns.SetMouseMode.)
		if ns.Mouse:IsAvailable() then
			return "click", self.mouse:GetName()
		end
		return nil
	end
	local job = Layout.GetOwnJob(command)
	if job then
		return "click", job[4]
	end
	return "cmd", command
end

-- Out of combat. Hands the header the current settings and binds everything.
function Bindings:Apply()
	local db = ns.db
	local header = self.header
	ClearOverrideBindings(header)

	for index = 1, 8 do
		header:SetAttribute("fc-key-" .. index, db.keys[index])
		for _, set in ipairs(Layout.SETS) do
			local kind, target = self:GetRoleBinding(set, index)
			header:SetAttribute(("fc-kind-%d-%d"):format(set, index), kind)
			header:SetAttribute(("fc-target-%d-%d"):format(set, index), target)
		end
	end

	for side = 1, 2 do
		local key = ns.Mouse:IsAvailable() and ns.Mouse:GetManagedKey(side) or nil
		local isSlotKey = false
		for index = 1, 8 do
			isSlotKey = isSlotKey or db.keys[index] == key
		end
		header:SetAttribute("fc-click-" .. side, key)
		header:SetAttribute("fc-clickcmd-" .. side, ns.Mouse.COMMANDS[side])
		header:SetAttribute("fc-clickslot-" .. side, isSlotKey or nil)
	end
	header:SetAttribute("fc-mouse", ns.Mouse:IsOut() and 1 or nil)
	TellMouseMode(header)
	header:SetAttribute("fc-wheel", (db.wheelTriggers and ns.Mouse:IsAvailable()) or nil)
	for side = 1, 2 do
		header:SetAttribute("fc-trigger-" .. side, db.modKeys[side])
	end
	-- Whether the triggers lock their set. A set that was locked does not outlive the setting.
	local lock = db.lockSets or nil
	if header:GetAttribute("fc-lock-sets") ~= lock then
		header:SetAttribute("fc-locked-set", nil)
		header:SetAttribute("fc-before-triggers", nil)
	end
	header:SetAttribute("fc-lock-sets", lock)

	header:SetAttribute("fc-scale-active", db.activeScale)
	header:SetAttribute("fc-alpha-inactive", db.inactiveAlpha)
	header:SetAttribute("fc-l", nil)
	header:SetAttribute("fc-r", nil)
	header:SetAttribute("fc-enabled", true)

	for side = 1, 2 do
		SetOverrideBindingClick(header, true, db.modKeys[side], self.triggers[side]:GetName(), "LeftButton")
	end
	header:Execute([[ self:RunAttribute("fc-apply") ]])
end

-- Out of combat. Gives every key back to the player's own bindings. A button the player bound
-- to the mouse button themselves is one of those, and still goes by the mouse mode setting.
function Bindings:Clear()
	local header = self.header
	self:ClearPageHolds()
	TellMouseMode(header)
	header:SetAttribute("fc-enabled", nil)
	header:SetAttribute("fc-l", nil)
	header:SetAttribute("fc-r", nil)
	header:SetAttribute("fc-locked-set", nil)
	header:SetAttribute("fc-before-triggers", nil)
	ClearOverrideBindings(header)
end

-- The set currently selected by the triggers (0 none, 1 left, 2 right, 3 both).
function Bindings:GetActiveSet()
	return self.header and self.header:GetAttribute("fc-set") or 0
end

---------------------------------------------------------------------------
-- Things that would stop the keys from reaching us; listed by /fc status
---------------------------------------------------------------------------
function Bindings:FindProblems()
	local db = ns.db
	local problems = {}

	local used = {}
	local function Claim(key, what)
		if used[key] then
			problems[#problems + 1] = ("%s is set for both %s and %s."):format(key, used[key], what)
		end
		used[key] = what
	end
	for index = 1, 8 do
		Claim(db.keys[index], Layout.GetButtonName(0, index))
	end
	Claim(db.modKeys[1], "the left trigger")
	Claim(db.modKeys[2], "the right trigger")

	-- While the controller is steering the mouse cursor the client turns these two buttons into
	-- mouse clicks and they never reach the key bindings.
	for _, cvar in ipairs({ "GamePadCursorLeftClick", "GamePadCursorRightClick" }) do
		local button = GetCVar(cvar)
		if button and button ~= "" and used[button] then
			problems[#problems + 1] = ("%s is also the controller's mouse-click button (%s), so it clicks instead while the mouse pointer is out."):format(button, cvar)
		end
	end
	for index = 1, 8 do
		if Layout.IsCursorRole(db.roles[index])
			and (db.keys[index] == ns.Mouse:GetManagedKey(1) or db.keys[index] == ns.Mouse:GetManagedKey(2)) then
			problems[#problems + 1] = ("%s is both the mouse button and a click button. While the pointer is out it clicks, so jump to put the pointer away."):format(
				Layout.GetButtonName(0, index))
		end
	end
	if ns.Mouse:IsEnabled() and not ns.Mouse:GetBarButtonName() and not GetBindingKey(Bindings.MOUSE_COMMAND) then
		problems[#problems + 1] = "No button brings the mouse pointer out. Click a no-trigger button on the bar and choose \"Mouse pointer on / off\", or give another button that job under Other buttons in the settings."
	end
	-- A button chosen on the Combinations page that cannot be held after all: FreeControl uses it
	-- now, or it has been given a job of its own somewhere else.
	for _, modifier in ipairs({ "Ctrl", "Alt", "Shift" }) do
		local chosen = db.standIns[modifier]
		if chosen and chosen ~= "none" and ns.CVars:GetCombinationButton(modifier) ~= chosen then
			problems[#problems + 1] = ("%s was chosen to be held as %s, but FreeControl uses that button itself or it has a job of its own, so it is not held for combinations."):format(
				Layout.GetKeyName(chosen), modifier)
		end
	end
	-- With this on, the game pins the pointer to the middle of the screen instead of letting the
	-- stick move it. CVars.lua turns it off; this says so if something turned it back on.
	if GetCVar("GamePadCursorCentering") == "1" then
		problems[#problems + 1] = "GamePadCursorCentering is on, which pins the mouse pointer to the middle of the screen. Turn it off with: /console GamePadCursorCentering 0"
	end
	for side, setting in ipairs({ "clickLeft", "clickRight" }) do
		if db[setting] ~= "game" and not ns.Mouse:GetManagedKey(side) then
			problems[#problems + 1] = ("%s is a trigger, so it cannot also be the %s mouse click. That click is left to the game. Change it with /fc click."):format(
				db[setting], side == 1 and "left" or "right")
		end
	end

	-- Other controller setups make a button stand in for Shift, Ctrl or Alt. FreeControl does not
	-- need that, and a held modifier changes what every other key and click does.
	for _, cvar in ipairs({ "GamePadEmulateShift", "GamePadEmulateCtrl", "GamePadEmulateAlt" }) do
		local button = GetCVar(cvar)
		if button and used[button] then
			problems[#problems + 1] = ("%s is also set to act as a modifier key (%s). Clear it with: /console %s none"):format(button, cvar, cvar)
		end
	end
	return problems
end
