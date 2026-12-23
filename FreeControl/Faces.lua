local addon, ns = ...

-- The game stores 28 actions per page. Keep the other four per character, not in another
-- page's slots, the stance bars or the player's keyboard bars. Only ordinary secure button
-- actions go through here, never macro text. A macro is named so reordering the list is safe.
local Faces = {}
ns.Faces = Faces

local function Valid(kind, id)
	if kind == "macro" then
		return type(id) == "string" and id ~= ""
	end
	return (kind == "spell" or kind == "item") and type(id) == "number" and id > 0 and id % 1 == 0
end

-- A mount from the journal is kept as the spell that summons it: one more spell, as far as the
-- pictures and the saved settings go. The journal's own button for a random favorite mount is a
-- spell too (Blizzard_MountCollection.xml gives it this one), under a mount number of its own.
local RANDOM_FAVORITE_MOUNT = 268435455
local RANDOM_FAVORITE_SPELL = 150544

-- The spell that summons a mount of the journal, or nothing where the game knows no such mount.
local function MountSpell(mount)
	if type(mount) ~= "number" or not (C_MountJournal and C_MountJournal.GetMountInfoByID) then return nil end
	if mount == RANDOM_FAVORITE_MOUNT then
		return C_Spell.GetSpellName(RANDOM_FAVORITE_SPELL) and RANDOM_FAVORITE_SPELL or nil
	end
	local _, spell = C_MountJournal.GetMountInfoByID(mount)
	return spell
end

-- Whether a spell is one that summons a mount of the journal.
local function IsMountSpell(spell)
	if spell == RANDOM_FAVORITE_SPELL then return true end
	return C_MountJournal ~= nil and C_MountJournal.GetMountFromSpell ~= nil and C_MountJournal.GetMountFromSpell(spell) ~= nil
end

ns.On("ADDON_LOADED", function(_, name)
	if name ~= addon then return end
	if type(FreeControlFaces) ~= "table" then FreeControlFaces = {} end
	for key, entry in pairs(FreeControlFaces) do
		if type(key) ~= "string" or not key:match("^F[123]%-[5678]$") or type(entry) ~= "table" or not Valid(entry.kind, entry.id) then
			FreeControlFaces[key] = nil
		end
	end
end)

-- Preload the type and its matching secure attribute, including for the two hidden pages.
function Faces.Prepare(header, key)
	local entry = FreeControlFaces[key]
	local kind, id = entry and entry.kind, entry and entry.id
	local value = id
	if kind == "item" then
		value = "item:" .. id
	elseif kind == "spell" and (entry.mount or IsMountSpell(id)) then
		-- The journal's mounts are in no spell book. A secure button summons one as "/cast Brown
		-- Horse" does: by the name of its spell.
		value = C_Spell.GetSpellName(id) or id
	end
	header:SetAttribute("fc-type-" .. key, kind)
	header:SetAttribute("fc-value-" .. key, value)
end

-- Updating a single slot must not reapply all settings: the player may be holding a page.
function Faces.Refresh(key)
	local header = ns.Bindings.header
	Faces.Prepare(header, key)
	header:Execute([[ self:RunAttribute("fc-assign") ]])
	ns.Buttons:UpdateFace(key)
end

-- Puts a mount back on the cursor as the journal would, from its place in the journal's list as
-- it is filtered just now. False where it is not in that list.
local function PickupMount(spell)
	if not (C_MountJournal and C_MountJournal.Pickup and C_MountJournal.GetNumDisplayedMounts and C_MountJournal.GetDisplayedMountInfo) then return false end
	if spell == RANDOM_FAVORITE_SPELL then
		C_MountJournal.Pickup(0)
		return GetCursorInfo() ~= nil
	end
	for index = 1, C_MountJournal.GetNumDisplayedMounts() do
		local _, shown = C_MountJournal.GetDisplayedMountInfo(index)
		if shown == spell then
			C_MountJournal.Pickup(index)
			return GetCursorInfo() ~= nil
		end
	end
	return false
end

local function Pickup(entry)
	if entry.kind == "spell" then
		if not ((entry.mount or IsMountSpell(entry.id)) and PickupMount(entry.id)) then
			C_Spell.PickupSpell(entry.id)
		end
	elseif entry.kind == "item" then
		C_Item.PickupItem(entry.id)
	else
		local index = GetMacroIndexByName(entry.id)
		if index and index > 0 then PickupMacro(index) end
	end
end

-- Called after the drag lock and combat checks in Buttons.lua. A spell or macro the player
-- no longer knows can still be taken off the bar, even when nothing lands on the cursor.
function Faces.Take(key)
	if GetCursorInfo() then return end
	Pickup(FreeControlFaces[key])
	FreeControlFaces[key] = nil
	Faces.Refresh(key)
end

function Faces.Drop(key)
	local kind, id, _, spell = GetCursorInfo()
	local mount
	if kind == "spell" then
		id = spell -- the second return is the spellbook index, not the spell ID
	elseif kind == "macro" then
		id = GetMacroInfo(id)
	elseif kind == "action" and id then
		local slot, subKind = id, nil
		kind, id, subKind = GetActionInfo(slot)
		if kind == "macro" then
			id = C_ActionBar.GetActionText(slot)
		elseif kind == "companion" and subKind == "MOUNT" and IsMountSpell(id) then
			kind, mount = "spell", true -- how an older client names a mount in a slot: by its spell
		end
	end
	-- A mount dragged out of the journal, or one that was in a slot of the game's.
	if kind == "mount" or kind == "summonmount" then
		kind, id, mount = "spell", MountSpell(id), true
	end
	if not Valid(kind, id) then
		UIErrorsFrame:AddMessage("Drop a spell, item, macro or mount here.", 1, 0.1, 0.1)
		return
	end
	local old = FreeControlFaces[key]
	FreeControlFaces[key] = { kind = kind, id = id, mount = mount }
	ClearCursor()
	Faces.Refresh(key)
	ns.Ranks:CheckSoon()
	if old then Pickup(old) end
end

-- The spell or item behind a macro is for display only. The secure click still runs the macro.
function Faces.Read(key)
	local entry = FreeControlFaces[key]
	if not entry then return end
	local id = entry.id
	-- In brackets: the game answers with more than the icon (a spell's original icon comes
	-- second), and what came after it was taken for a macro's name and written on the button.
	if entry.kind == "spell" then
		return id, nil, (C_Spell.GetSpellTexture(id))
	elseif entry.kind == "item" then
		return nil, id, (C_Item.GetItemIconByID(id))
	end
	local name, icon = GetMacroInfo(id)
	local spell = name and GetMacroSpell(id)
	if ns.IsSealed(spell) then spell = nil end
	local item
	if name and not spell then
		local _, link = GetMacroItem(id)
		if not ns.IsSealed(link) and link then item = tonumber(link:match("item:(%d+)")) end
	end
	return spell, item, icon, id
end

function Faces.Usable(fc)
	local usable, lacking, inRange
	if fc.spell then
		usable, lacking = C_Spell.IsSpellUsable(fc.spell)
		inRange = C_Spell.IsSpellInRange(fc.spell, "target")
	elseif fc.item then
		usable, lacking = C_Item.IsUsableItem(fc.item)
		inRange = C_Item.IsItemInRange(fc.item, "target")
	else
		usable = true
	end
	fc.outOfRange = not ns.IsSealed(inRange) and inRange == false
	return usable, lacking
end

function Faces.Cooldown(fc)
	if fc.spell then
		local info = C_Spell.GetSpellCooldown(fc.spell)
		local duration = info and info.isActive and C_Spell.GetSpellCooldownDuration(fc.spell)
		if duration then
			fc.cooldown:SetCooldownFromDurationObject(duration)
			return
		end
	elseif fc.item then
		local start, duration = C_Item.GetItemCooldown(fc.item)
		if not ns.IsSealed(start) and not ns.IsSealed(duration) and start and duration and duration > 0 then
			fc.cooldown:SetCooldown(start, duration)
			return
		end
	end
	fc.cooldown:Clear()
end
