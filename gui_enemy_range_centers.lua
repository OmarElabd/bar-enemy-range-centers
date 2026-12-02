local widget = widget ---@type Widget

function widget:GetInfo()
	return {
		name = "Enemy Range Centers",
		desc = "Marks the center point of enemy anti-nuke circles, shield bubbles (Keeper etc.) and radar jammer circles. Toggle with /enemycenters_anti, /enemycenters_shield and /enemycenters_jammer",
		author = "Omar",
		date = "2026-11-21",
		license = "GNU GPL, v2 or later",
		layer = 0,
		enabled = true,
	}
end

--------------------------------------------------------------------------------
-- Config
--------------------------------------------------------------------------------

local showAnti = true
local showShield = true
local showJammer = true

-- Settings > Plugin toggles (sub-options under this widget's entry)
local WIDGET_NAME = "Enemy Range Centers"
local OPTION_PREFIX = "enemy_range_centers__"
local OPTION_SPECS = {
	{ key = "anti", name = "Anti-nuke centers", description = "Mark the center of enemy anti-nuke coverage circles." },
	{ key = "shield", name = "Shield centers", description = "Mark the center of enemy shield bubbles (Keeper etc.)." },
	{ key = "jammer", name = "Radar jammer centers", description = "Mark the center of enemy radar jammer circles." },
}
local optionsRegistered = false
local SHIELD_INCLUDE_COMMANDERS = false -- evolving commanders can carry shields too; off to avoid clutter

-- colors roughly match Defense Range GL4 (anti rings) and Jammer Preview (enemy jammer outline)
local ANTI_COLOR = { 1.0, 0.95, 0.2, 0.95 }
local SHIELD_COLOR = { 0.35, 0.8, 1.0, 0.95 }
local JAMMER_COLOR = { 0.95, 0.45, 0.55, 0.95 }
local OUTLINE_COLOR = { 0, 0, 0, 0.7 }
local GHOST_ALPHA_MULT = 0.5 -- buildings last seen but now out of sight are drawn dimmer

-- Markers have a fixed size in the world, so they shrink on screen as you zoom out,
-- like the range circles they mark, but never below MIN_PIXELS so they stay findable.
local MARKER_SIZE = 12 -- elmos, half the width of the cross
local MIN_PIXELS = 6 -- smallest on-screen half width

local MIN_JAMMER_RANGE = 32 -- smaller jam radii cover no radar cell (same cutoff BAR uses)
local CLEANUP_SECONDS = 1 -- how often ghosts are checked against current sight

--------------------------------------------------------------------------------
-- Locals
--------------------------------------------------------------------------------

local spGetUnitDefID = Spring.GetUnitDefID
local spGetUnitPosition = Spring.GetUnitPosition
local spGetUnitAllyTeam = Spring.GetUnitAllyTeam
local spGetUnitTeam = Spring.GetUnitTeam
local spGetMyAllyTeamID = Spring.GetMyAllyTeamID
local spGetSpectatingState = Spring.GetSpectatingState
local spGetPositionLosState = Spring.GetPositionLosState
local spGetGroundHeight = Spring.GetGroundHeight
local spGetCameraPosition = Spring.GetCameraPosition
local spGetAllUnits = Spring.GetAllUnits
local spIsGUIHidden = Spring.IsGUIHidden

local glColor = gl.Color
local glLineWidth = gl.LineWidth
local spGetCameraFOV = Spring.GetCameraFOV
local spGetViewGeometry = Spring.GetViewGeometry
local glBeginEnd = gl.BeginEnd
local glVertex = gl.Vertex
local glDepthTest = gl.DepthTest
local GL_LINES = GL.LINES
local GL_TRIANGLE_FAN = GL.TRIANGLE_FAN

local mathMax, mathMin, mathSqrt, mathCos, mathSin, mathPi = math.max, math.min, math.sqrt, math.cos, math.sin, math.pi

local gaiaTeamID = Spring.GetGaiaTeamID()

-- unitDefID -> { anti = bool, shield = bool, jammer = bool, mobile = bool }
local trackedDefs = {}
for unitDefID, ud in pairs(UnitDefs) do
	local isAnti, isShield = false, false
	for _, w in ipairs(ud.weapons or {}) do
		local wd = WeaponDefs[w.weaponDef]
		if wd then
			if (wd.interceptor or 0) > 0 and (wd.coverageRange or 0) > 0 then
				isAnti = true
			end
			if (wd.shieldRadius or 0) > 0 then
				isShield = true
			end
		end
	end
	if isShield and not SHIELD_INCLUDE_COMMANDERS and ud.customParams and ud.customParams.iscommander then
		isShield = false
	end
	local isJammer = (ud.radarDistanceJam or 0) >= MIN_JAMMER_RANGE
	if isAnti or isShield or isJammer then
		trackedDefs[unitDefID] = { anti = isAnti, shield = isShield, jammer = isJammer, mobile = ud.canMove == true }
	end
end

-- unitID -> { def = trackedDefs entry, x, y, z, ghost = bool }
local tracked = {}
local myAllyTeamID = spGetMyAllyTeamID()
local fullView = false
local cleanupTimer = 0

--------------------------------------------------------------------------------
-- Tracking
--------------------------------------------------------------------------------

local function isEnemy(unitID)
	local allyTeamID = spGetUnitAllyTeam(unitID)
	if not allyTeamID or spGetUnitTeam(unitID) == gaiaTeamID then
		return false
	end
	if fullView then
		return true -- spectating with full view: everyone's antis and jammers count
	end
	return allyTeamID ~= myAllyTeamID
end

local function consider(unitID)
	tracked[unitID] = nil
	local unitDefID = spGetUnitDefID(unitID)
	local def = unitDefID and trackedDefs[unitDefID]
	if not def or not isEnemy(unitID) then
		return
	end
	-- mid position: jammers emit from the model's mid point; for buildings it matches the base x/z anyway
	local _, _, _, mx, my, mz = spGetUnitPosition(unitID, true)
	if not mx then
		return
	end
	tracked[unitID] = { def = def, x = mx, y = my, z = mz, ghost = false }
end

local function rescan()
	local spec, fv = spGetSpectatingState()
	fullView = spec and fv or false
	myAllyTeamID = spGetMyAllyTeamID()
	tracked = {}
	for _, unitID in ipairs(spGetAllUnits()) do
		consider(unitID)
	end
end

--------------------------------------------------------------------------------
-- Options
--------------------------------------------------------------------------------

local function getSetting(key)
	if key == "anti" then
		return showAnti
	elseif key == "shield" then
		return showShield
	end
	return showJammer
end

local function setSetting(key, value)
	if key == "anti" then
		showAnti = value
	elseif key == "shield" then
		showShield = value
	else
		showJammer = value
	end
end

local function registerOptions()
	if optionsRegistered then
		return
	end
	if not (WG["options"] and WG["options"].addOptions) then
		return
	end
	local options = {}
	for _, spec in ipairs(OPTION_SPECS) do
		local key = spec.key
		options[#options + 1] = {
			id = OPTION_PREFIX .. key,
			widgetname = WIDGET_NAME,
			name = spec.name,
			description = spec.description,
			type = "bool",
			value = getSetting(key),
			onchange = function(_, value)
				setSetting(key, value)
			end,
		}
	end
	WG["options"].addOptions(options)
	optionsRegistered = true
end

local function unregisterOptions()
	if WG["options"] and WG["options"].removeOptions then
		local ids = {}
		for _, spec in ipairs(OPTION_SPECS) do
			ids[#ids + 1] = OPTION_PREFIX .. spec.key
		end
		WG["options"].removeOptions(ids)
	end
	optionsRegistered = false
end

-- a /enemycenters_* command changed a setting: re-list the options so the toggles match
local function refreshOptions()
	if optionsRegistered then
		unregisterOptions()
		registerOptions()
	end
end

local function toggleCommand(key, label)
	setSetting(key, not getSetting(key))
	Spring.Echo("Enemy Range Centers: " .. label .. " centers " .. (getSetting(key) and "on" or "off"))
	refreshOptions()
end

function widget:Initialize()
	widgetHandler.actionHandler:AddAction(self, "enemycenters_anti", function()
		toggleCommand("anti", "anti-nuke")
	end, nil, "t")
	widgetHandler.actionHandler:AddAction(self, "enemycenters_shield", function()
		toggleCommand("shield", "shield")
	end, nil, "t")
	widgetHandler.actionHandler:AddAction(self, "enemycenters_jammer", function()
		toggleCommand("jammer", "jammer")
	end, nil, "t")
	rescan()
	registerOptions()
end

function widget:Shutdown()
	widgetHandler.actionHandler:RemoveAction(self, "enemycenters_anti")
	widgetHandler.actionHandler:RemoveAction(self, "enemycenters_shield")
	widgetHandler.actionHandler:RemoveAction(self, "enemycenters_jammer")
	unregisterOptions()
end

function widget:GetConfigData()
	return { showAnti = showAnti, showShield = showShield, showJammer = showJammer }
end

function widget:SetConfigData(data)
	if type(data) ~= "table" then
		return
	end
	if type(data.showAnti) == "boolean" then
		showAnti = data.showAnti
	end
	if type(data.showShield) == "boolean" then
		showShield = data.showShield
	end
	if type(data.showJammer) == "boolean" then
		showJammer = data.showJammer
	end
end

function widget:PlayerChanged()
	rescan()
end

function widget:UnitEnteredLos(unitID)
	consider(unitID)
end

function widget:UnitCreated(unitID)
	consider(unitID) -- covers full-view spectating, where nothing "enters" LOS
end

function widget:UnitGiven(unitID)
	consider(unitID)
end

function widget:UnitTaken(unitID)
	consider(unitID)
end

function widget:UnitDestroyed(unitID)
	tracked[unitID] = nil
end

function widget:UnitLeftLos(unitID)
	local t = tracked[unitID]
	if not t then
		return
	end
	if t.def.mobile then
		tracked[unitID] = nil -- where a mobile unit went is unknown
	else
		t.ghost = true -- a building stays put; keep its last known center
	end
end

function widget:Update(dt)
	-- Settings may load after this widget; keep trying until the options are listed
	if not optionsRegistered then
		registerOptions()
	end
	cleanupTimer = cleanupTimer + dt
	if cleanupTimer < CLEANUP_SECONDS then
		return
	end
	cleanupTimer = 0
	-- drop ghosts whose spot is back in sight but the unit is no longer there (died out of view)
	for unitID, t in pairs(tracked) do
		if t.ghost then
			local _, inLos = spGetPositionLosState(t.x, t.y, t.z, myAllyTeamID)
			if inLos and not spGetUnitDefID(unitID) then
				tracked[unitID] = nil
			end
		end
	end
end

--------------------------------------------------------------------------------
-- Drawing
--------------------------------------------------------------------------------

local DOT_SEGMENTS = 12

local function crossVerts(x, y, z, s)
	glVertex(x - s, y, z)
	glVertex(x + s, y, z)
	glVertex(x, y, z - s)
	glVertex(x, y, z + s)
end

local function dotVerts(x, y, z, r)
	glVertex(x, y, z)
	for i = 0, DOT_SEGMENTS do
		local a = (i / DOT_SEGMENTS) * 2 * mathPi
		glVertex(x + r * mathCos(a), y, z + r * mathSin(a))
	end
end

-- focal: screen pixels per elmo at a distance of one elmo (from the camera's field of view)
local function drawMarker(x, z, color, alphaMult, camX, camY, camZ, focal)
	local y = mathMax(spGetGroundHeight(x, z), 0) + 3 -- sit on the water surface over sea
	local dx, dy, dz = x - camX, y - camY, z - camZ
	local pixelsPerElmo = focal / mathMax(1, mathSqrt(dx * dx + dy * dy + dz * dz))
	local size = mathMax(MARKER_SIZE, MIN_PIXELS / pixelsPerElmo)
	local pixels = size * pixelsPerElmo -- on-screen half width; line widths follow it

	glLineWidth(mathMin(5, mathMax(2, pixels * 0.3)))
	glColor(OUTLINE_COLOR[1], OUTLINE_COLOR[2], OUTLINE_COLOR[3], OUTLINE_COLOR[4] * alphaMult)
	glBeginEnd(GL_LINES, crossVerts, x, y, z, size)
	glBeginEnd(GL_TRIANGLE_FAN, dotVerts, x, y, z, size * 0.3)

	glLineWidth(mathMin(2, mathMax(1, pixels * 0.12)))
	glColor(color[1], color[2], color[3], color[4] * alphaMult)
	glBeginEnd(GL_LINES, crossVerts, x, y, z, size)
	glBeginEnd(GL_TRIANGLE_FAN, dotVerts, x, y, z, size * 0.2)
end

function widget:DrawWorld()
	if (not showAnti and not showShield and not showJammer) or spIsGUIHidden() or not next(tracked) then
		return
	end
	local camX, camY, camZ = spGetCameraPosition()
	local _, viewHeight = spGetViewGeometry()
	local fov = (spGetCameraFOV and spGetCameraFOV()) or 45
	local focal = (viewHeight * 0.5) / math.tan(math.rad(fov) * 0.5)
	glDepthTest(false)
	for unitID, t in pairs(tracked) do
		if not t.ghost and t.def.mobile then
			local _, _, _, mx, my, mz = spGetUnitPosition(unitID, true)
			if mx then
				t.x, t.y, t.z = mx, my, mz
			end
		end
		local alphaMult = t.ghost and GHOST_ALPHA_MULT or 1
		-- one marker per unit; if a unit is several kinds, anti beats shield beats jammer
		if showAnti and t.def.anti then
			drawMarker(t.x, t.z, ANTI_COLOR, alphaMult, camX, camY, camZ, focal)
		elseif showShield and t.def.shield then
			drawMarker(t.x, t.z, SHIELD_COLOR, alphaMult, camX, camY, camZ, focal)
		elseif showJammer and t.def.jammer then
			drawMarker(t.x, t.z, JAMMER_COLOR, alphaMult, camX, camY, camZ, focal)
		end
	end
	glLineWidth(1)
	glColor(1, 1, 1, 1)
	glDepthTest(true)
end
