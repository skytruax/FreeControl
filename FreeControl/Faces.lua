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
	header:SetAttribute("fc-type-" .. key, kind)
	header:SetAttribute("fc-value-" .. key, kind == "item" and ("item:" .. id) or id)
end

-- Updating a single slot must not reapply all settings: the player may be holding a page.
function Faces.Refresh(key)
	local header = ns.Bindings.header
	Faces.Prepare(header, key)
	header:Execute([[ self:RunAttribute("fc-assign") ]])
	ns.Buttons:UpdateFace(key)
end

local function Pickup(entry)
	if entry.kind == "spell" then
		C_Spell.PickupSpell(entry.id)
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
	if kind == "spell" then
		id = spell -- the second return is the spellbook index, not the spell ID
	elseif kind == "macro" then
		id = GetMacroInfo(id)
	elseif kind == "action" and id then
		local slot = id
		kind, id = GetActionInfo(slot)
		if kind == "macro" then id = C_ActionBar.GetActionText(slot) end
	end
	if not Valid(kind, id) then
		UIErrorsFrame:AddMessage("Drop a spell, item or macro here.", 1, 0.1, 0.1)
		return
	end
	local old = FreeControlFaces[key]
	FreeControlFaces[key] = { kind = kind, id = id }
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
	if entry.kind == "spell" then
		return id, nil, C_Spell.GetSpellTexture(id)
	elseif entry.kind == "item" then
		return nil, id, C_Item.GetItemIconByID(id)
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
