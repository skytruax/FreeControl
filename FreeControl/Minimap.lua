local _, ns = ...

-- A button on the edge of the minimap that opens FreeControl's settings and closes them again.
-- Without it the settings are reached by /fc alone, which is typing, and a controller has no
-- keys. It can be dragged around the minimap, and switched off on the settings page.
local MinimapButton = {}
ns.Minimap = MinimapButton

local DEFAULT_ANGLE = 215 -- degrees, counter-clockwise from the minimap's right-hand side

-- Where the button sits: on a circle just outside the minimap's edge.
local function Place(button, angle)
	local radians = math.rad(angle)
	local width = Minimap:GetWidth()
	if not width or width <= 0 then
		width = 140 -- not laid out yet: the size the game's minimap has
	end
	local radius = width / 2 + 5
	button:ClearAllPoints()
	button:SetPoint("CENTER", Minimap, "CENTER", math.cos(radians) * radius, math.sin(radians) * radius)
end

-- The angle from the middle of the minimap to the mouse pointer, in degrees.
local function PointerAngle()
	local x, y = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale() or 1
	local centreX, centreY = Minimap:GetCenter()
	if not (x and y and centreX and centreY) or scale == 0 then
		return nil
	end
	return math.deg(math.atan2(y / scale - centreY, x / scale - centreX)) % 360
end

-- Opens the settings on FreeControl's page; with the settings window up, closes it.
function MinimapButton:ToggleSettings()
	local window = SettingsPanel
	if window and window:IsShown() then
		if HideUIPanel then
			HideUIPanel(window)
		else
			window:Hide()
		end
		return
	end
	ns.Options:Open()
end

local function Create()
	local button = CreateFrame("Button", "FreeControlMinimapButton", Minimap)
	button:SetSize(31, 31)
	button:SetFrameStrata("MEDIUM")
	button:SetFrameLevel(8)
	button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	button:RegisterForDrag("LeftButton")
	button:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

	local back = button:CreateTexture(nil, "BACKGROUND")
	back:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	back:SetSize(20, 20)
	back:SetPoint("TOPLEFT", 7, -5)
	local icon = button:CreateTexture(nil, "ARTWORK")
	icon:SetTexture("Interface\\AddOns\\FreeControl\\Art\\Logo")
	icon:SetSize(18, 18)
	icon:SetPoint("TOPLEFT", 7, -6)
	local ring = button:CreateTexture(nil, "OVERLAY")
	ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	ring:SetSize(53, 53)
	ring:SetPoint("TOPLEFT")

	button:SetScript("OnClick", function()
		ns.Try(MinimapButton.ToggleSettings, MinimapButton)
	end)
	-- Dragged, it goes round the minimap after the pointer, and stays where it is let go.
	local function Follow(self)
		local angle = PointerAngle()
		if angle then
			ns.db.minimapAngle = angle
			Place(self, angle)
		end
	end
	button:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", Follow)
	end)
	button:SetScript("OnDragStop", function(self)
		self:SetScript("OnUpdate", nil)
	end)
	button:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("FreeControl")
		GameTooltip:AddLine("Click to open the settings, and again to close them.", 1, 1, 1, true)
		GameTooltip:AddLine("Drag to move this button round the minimap.", 1, 1, 1, true)
		GameTooltip:Show()
	end)
	button:SetScript("OnLeave", function()
		GameTooltip:Hide()
	end)
	return button
end

-- Shows the button or hides it, by the setting. It is an ordinary frame: this works in a fight.
function MinimapButton:Apply()
	if not Minimap or not ns.db then
		return
	end
	if not ns.db.minimapIcon then
		if self.button then
			self.button:Hide()
		end
		return
	end
	if not self.button then
		self.button = Create()
	end
	Place(self.button, tonumber(ns.db.minimapAngle) or DEFAULT_ANGLE)
	self.button:Show()
end

-- For the tick box on the settings page and for /fc minimap.
function MinimapButton:SetShown(shown)
	ns.db.minimapIcon = shown and true or false
	self:Apply()
	ns.Options:Sync()
end

ns.On("PLAYER_LOGIN", function()
	MinimapButton:Apply()
end)
