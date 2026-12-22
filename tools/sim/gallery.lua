-- Screenshot scenario. capture-gallery.py supplies page, held, style, spells, scale and matte.
local ns = FreeControl

-- This simulator reports where the controller slots start, but not which are valid.
local first = C_GamepadUI.GetFirstGamepadActionStorageSlotIndex()
C_GamepadUI.IsValidGamepadActionStorageSlotIndex = function(slot)
	return slot >= first and slot < first + 3 * 28 + 5 * 8
end
ns.db.slotSource = "gamepad"
ns.db.page = face and 1 or page
if face then
	local spellTexture = C_Spell.GetSpellTexture
	C_Spell.GetSpellTexture = function(id, ...)
		if id == face then return ns.ART .. "Gallery-" .. id end
		return spellTexture(id, ...)
	end
	-- The simulator's spellbook doesn't contain the example character's learned spells.
	local usable = C_Spell.IsSpellUsable
	C_Spell.IsSpellUsable = function(id)
		if id == face then return true, false end
		return usable(id)
	end
	FreeControlFaces["F" .. page .. "-6"] = { kind = "spell", id = face }
	ns.SetMouseMode(false)
end
ns.db.labelStyle = style
ns.db.scale = scale / UIParent:GetEffectiveScale()
ns.db.point = { 0, UIParent:GetHeight() / 2 }
ns.Refresh()
if face then
	local hold = page == 3 and FreeControlPageHold3 or FreeControlPageHold2
	-- The screenshot runner has no SimInput. Run the same snippet as the tested click.
	hold:Execute("local down = true\n" .. hold:GetAttribute("_onclick"))
	if page == 1 then hold:Execute("local down = false\n" .. hold:GetAttribute("_onclick")) end
	assert(FreeControlKey0_6:GetAttribute("spell") == face and ns.db.page == 1, "wrong held action")
end

-- Only the action texture lookup needs the scratch art. Let the normal slot change
-- handler choose icons, masks, badges and glyphs, and leave the default roles alone.
local texture = C_ActionBar.GetActionTexture
local icons = {}
C_ActionBar.GetActionTexture = function(slot)
	return icons[slot] or texture(slot)
end
local n = 0
for _, set in ipairs(ns.Layout.SETS) do
	for index = 1, 8 do
		if ns.Buttons:IsActionSlot(set, index) and not (face and set == 0 and index == 6) then
			local slot = assert(ns.Buttons:GetSlot(set, index), "missing controller slot")
			n = n + 1
			local spell = spells[n]
			if spell then
				A_Admin.SetActionSlot(slot, spell)
				local kind, id = GetActionInfo(slot)
				assert(kind == "spell" and id == spell, "unexpected action in slot " .. slot)
				icons[slot] = ns.ART .. "Gallery-" .. id
			else
				A_Admin.ClearActionSlot(slot)
			end
		end
	end
end
assert(n == 28 and (#spells == 0 or #spells == n), "unexpected number of actions")
A_Admin.FireEvent("ACTIONBAR_SLOT_CHANGED", 0)

-- Out of combat, use the header's own trigger handling and feedback.
local header = ns.Bindings.header
header:SetAttribute("fc-l", (held == 1 or held == 3) and 1 or nil)
header:SetAttribute("fc-r", (held == 2 or held == 3) and 1 or nil)
header:Execute([[ self:RunAttribute("fc-apply") ]])
assert(ns.Bindings:GetActiveSet() == held and ns.Layout.GetPage() == page, "unexpected trigger or page")
assert(ns.Layout.GetStyleKey() == style and ns.Layout.GetSlotSource() == "gamepad", "unexpected controller layout")
assert(ns.Bars.pager:IsVisible() and ns.Bars.pager.number:GetText() == tostring(page), "missing page number")
assert(#ns.GetProblems() == 0, "FreeControl reported a problem")

-- The simulator has an opaque clear colour. Give the two renders known mattes.
local bg = ns.Bars.root:CreateTexture(nil, "BACKGROUND", nil, -8)
bg:SetAllPoints(UIParent)
bg:SetColorTexture(matte, matte, matte, 1)
