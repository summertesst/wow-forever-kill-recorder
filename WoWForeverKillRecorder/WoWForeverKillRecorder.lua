local ADDON_NAME = ...
local RECENT_SECONDS = 30
local ALERT_COOLDOWN = 60
local MAX_ASSISTS = 5
local MARKER_TEXTURE = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8"
local OPPONENT_STATS_VERSION = 3

WoWForeverKillRecorderDB = WoWForeverKillRecorderDB or {}
if not WoWForeverKillRecorderDB.records then
    WoWForeverKillRecorderDB.records = {
        battleground = {},
        outdoor = {},
    }

    for _, record in ipairs(WoWForeverKillRecorderDB.deaths or {}) do
        local category = record.category == "battleground" and "battleground" or "outdoor"
        record.category = category
        table.insert(WoWForeverKillRecorderDB.records[category], record)
    end

    WoWForeverKillRecorderDB.deaths = nil
end
WoWForeverKillRecorderDB.records.battleground =
    WoWForeverKillRecorderDB.records.battleground or {}
WoWForeverKillRecorderDB.records.outdoor =
    WoWForeverKillRecorderDB.records.outdoor or {}
WoWForeverKillRecorderDB.settings = WoWForeverKillRecorderDB.settings or {
    alertEnabled = true,
    mode = "killer",
}
WoWForeverKillRecorderDB.settings.alertEnabled =
    WoWForeverKillRecorderDB.settings.alertEnabled ~= false
WoWForeverKillRecorderDB.settings.alertRevengeEnabled =
    WoWForeverKillRecorderDB.settings.alertRevengeEnabled ~= false
WoWForeverKillRecorderDB.settings.recordBattlegroundAssists =
    WoWForeverKillRecorderDB.settings.recordBattlegroundAssists == true
local savedMode = WoWForeverKillRecorderDB.settings.mode
WoWForeverKillRecorderDB.settings.mode =
    savedMode == "all" and "all" or "killer"
if savedMode == "off" then
    WoWForeverKillRecorderDB.settings.alertEnabled = false
end
WoWForeverKillRecorderDB.opponents = WoWForeverKillRecorderDB.opponents or {}

local recent = {}
local visibleLevels = {}
local alertTimes = {}
local playerGUID
local combatSequence = 0
local settingsCategory
local recordsFrame
local recordsContent
local recordsText
local recordsCategory = "all"
local recordsView = "people"
local expandedOpponentKey
local opponentSortKey = "time"
local opponentSortAscending = false
local opponentHeaderButtons = {}
local opponentRows = {}
local opponentDetailTexts = {}
local createSettings
local refreshOpponentRecords
local watchlistCache
local watchlistCacheMode
local watchlistCacheCount

local function now()
    return time()
end

local function text(value)
    return value and value ~= "" and value or "未知"
end

local function displayName(value)
    value = text(value)
    local characters = 0
    local lastByte = #value

    for index = 1, #value do
        local byte = value:byte(index)
        if byte < 128 or byte >= 192 then
            characters = characters + 1
            if characters == 13 then
                lastByte = index - 1
                break
            end
        end
    end

    if characters > 12 then
        return value:sub(1, lastByte) .. "…"
    end

    return value
end

local function rememberVisibleUnit(unit)
    if not UnitExists(unit) then
        return
    end

    local guid = UnitGUID(unit)
    if guid then
        visibleLevels[guid] = {
            level = UnitLevel(unit),
            class = UnitClass(unit),
            name = UnitName(unit),
        }
    end
end

local function refreshVisibleUnits()
    rememberVisibleUnit("player")
    rememberVisibleUnit("target")
    rememberVisibleUnit("focus")
    rememberVisibleUnit("mouseover")

    for i = 1, 4 do
        rememberVisibleUnit("party" .. i)
    end

    for i = 1, 40 do
        rememberVisibleUnit("raid" .. i)
        rememberVisibleUnit("nameplate" .. i)
    end
end

local function participantInfo(guid, name)
    local visible = visibleLevels[guid] or {}
    local localizedClass, englishClass = GetPlayerInfoByGUID(guid)

    return {
        guid = guid,
        name = text(name or visible.name),
        class = text(localizedClass or visible.class),
        classToken = englishClass,
        level = visible.level or 0,
    }
end

local function isRecent(timestamp)
    return timestamp and now() - timestamp <= RECENT_SECONDS
end

local function isHostile(sourceGUID, sourceFlags)
    if not sourceGUID or sourceGUID == playerGUID then
        return false
    end

    if sourceFlags and COMBATLOG_OBJECT_REACTION_HOSTILE
        and bit.band(sourceFlags, COMBATLOG_OBJECT_REACTION_HOSTILE) ~= 0 then
        return true
    end

    return GetPlayerInfoByGUID(sourceGUID) ~= nil
end

local function rememberDamage(sourceGUID, sourceName, sourceFlags)
    if not isHostile(sourceGUID, sourceFlags) then
        return
    end

    local participant = recent[sourceGUID] or participantInfo(sourceGUID, sourceName)
    participant.name = text(sourceName or participant.name)
    combatSequence = combatSequence + 1
    participant.lastAt = now()
    participant.lastSeen = combatSequence
    recent[sourceGUID] = participant
end

local function collectParticipants()
    local participants = {}

    for guid, participant in pairs(recent) do
        if isRecent(participant.lastAt) then
            participants[#participants + 1] = {
                guid = guid,
                name = participant.name,
                class = participant.class,
                classToken = participant.classToken,
                level = participant.level,
                lastSeen = participant.lastSeen,
            }
        else
            recent[guid] = nil
        end
    end

    table.sort(participants, function(a, b)
        return a.lastSeen > b.lastSeen
    end)

    return participants
end

local function currentLocation()
    return {
        zone = text(GetZoneText()),
        subzone = text(GetSubZoneText()),
    }
end

local function currentCategory()
    local _, instanceType = IsInInstance()
    if instanceType == "pvp" or instanceType == "arena" then
        return "battleground", instanceType
    end
    return "outdoor", "none"
end

local function categoryLabel(category)
    if category == "all" then
        return "全部"
    end
    return category == "battleground" and "战场" or "野外"
end

local function categoryRecords(category)
    if category == "all" then
        local records = {}
        for _, name in ipairs({ "battleground", "outdoor" }) do
            for _, record in ipairs(WoWForeverKillRecorderDB.records[name]) do
                records[#records + 1] = record
            end
        end
        table.sort(records, function(a, b)
            return a.timestamp > b.timestamp
        end)
        return records
    end

    return WoWForeverKillRecorderDB.records[category] or {}
end

local function recordAssists(record)
    local source = record.assists
    if not source then
        source = {}
        for index, participant in ipairs(record.participants or {}) do
            if index > 1 then
                source[#source + 1] = participant
            end
        end
    end

    local assists = {}
    for index, participant in ipairs(source) do
        if index > MAX_ASSISTS then
            break
        end
        if participant then
            assists[#assists + 1] = participant
        end
    end
    return assists
end

local function assistText(record)
    local assists = recordAssists(record)
    if #assists == 0 then
        return "助攻：无"
    end

    local names = {}
    for _, participant in ipairs(assists) do
        local level = participant.level or 0
        names[#names + 1] = string.format(
            "%s（%s，%s级）",
            displayName(participant.name),
            text(participant.class),
            text(level > 0 and level or nil)
        )
    end
    return "助攻：" .. table.concat(names, "、")
end

local function targetText(target)
    if not target then
        return "未知"
    end
    local level = target.level or 0
    return string.format(
        "%s（%s，%s级）",
        displayName(target.name),
        text(target.class),
        text(level > 0 and level or nil)
    )
end

local function opponentKey(guid, name)
    if guid and guid ~= "" then
        return guid
    end
    if name and name ~= "" and name ~= "未知" then
        return "name:" .. name
    end
end

local function recordTargetKey(target)
    if not target then
        return
    end
    return opponentKey(nil, target.name) or opponentKey(target.guid, target.name)
end

local function opponentStats(guid, name, class)
    local key = opponentKey(guid, name)
    if not key then
        return
    end

    local stats = WoWForeverKillRecorderDB.opponents[key]
    local nameKey = opponentKey(nil, name)
    if guid and nameKey and key ~= nameKey then
        local nameStats = WoWForeverKillRecorderDB.opponents[nameKey]
        if stats and nameStats and stats ~= nameStats then
            stats.deaths = (stats.deaths or 0) + (nameStats.deaths or 0)
            stats.kills = (stats.kills or 0) + (nameStats.kills or 0)
            if not stats.name or stats.name == "未知" then
                stats.name = nameStats.name
            end
            if not stats.class or stats.class == "未知" then
                stats.class = nameStats.class
            end
            WoWForeverKillRecorderDB.opponents[nameKey] = nil
        elseif not stats and nameStats then
            stats = nameStats
            WoWForeverKillRecorderDB.opponents[nameKey] = nil
            WoWForeverKillRecorderDB.opponents[key] = stats
        end
    end

    if not stats then
        stats = {
            name = text(name),
            class = text(class),
            deaths = 0,
            assists = 0,
            kills = 0,
        }
        WoWForeverKillRecorderDB.opponents[key] = stats
    end

    stats.name = text(name or stats.name)
    stats.class = text(class or stats.class)
    return stats
end

local function registerOpponentDeath(killer)
    if not killer then
        return
    end

    local stats = opponentStats(killer.guid, killer.name, killer.class)
    if stats then
        stats.deaths = (stats.deaths or 0) + 1
    end
end

local function registerOpponentAssist(assist)
    if not assist then
        return
    end

    local stats = opponentStats(assist.guid, assist.name, assist.class)
    if stats then
        stats.assists = (stats.assists or 0) + 1
    end
end

local function registerOpponentKill(guid, name)
    local stats = opponentStats(guid, name)
    if stats then
        stats.kills = (stats.kills or 0) + 1
    end
end

local function rebuildOpponentStats(preserveKills)
    local kills = {}
    if preserveKills then
        for key, stats in pairs(WoWForeverKillRecorderDB.opponents) do
            kills[key] = stats.kills or 0
        end
    end

    WoWForeverKillRecorderDB.opponents = {}
    for _, record in ipairs(categoryRecords("all")) do
        registerOpponentDeath(record.killer)
        for _, assist in ipairs(recordAssists(record)) do
            registerOpponentAssist(assist)
        end
    end

    if preserveKills then
        for key, count in pairs(kills) do
            if WoWForeverKillRecorderDB.opponents[key] then
                WoWForeverKillRecorderDB.opponents[key].kills = count
            end
        end
    end

    WoWForeverKillRecorderDB.opponentsVersion = OPPONENT_STATS_VERSION
end

local function initializeOpponentStats()
    if WoWForeverKillRecorderDB.opponentsVersion ~= OPPONENT_STATS_VERSION then
        rebuildOpponentStats(false)
    end
end

local function opponentSummary(target)
    local stats = target and opponentStats(target.guid, target.name, target.class)
    if not stats then
        return 0, 0, 0
    end
    return stats.deaths or 0, stats.kills or 0, stats.assists or 0
end

local function watchlist()
    local mode = WoWForeverKillRecorderDB.settings.mode
    local recordCount = #WoWForeverKillRecorderDB.records.battleground
        + #WoWForeverKillRecorderDB.records.outdoor
    if watchlistCache
        and watchlistCacheMode == mode
        and watchlistCacheCount == recordCount then
        return watchlistCache.guids, watchlistCache.names
    end

    local guids, names = {}, {}

    for _, category in ipairs({ "battleground", "outdoor" }) do
        for _, record in ipairs(WoWForeverKillRecorderDB.records[category]) do
            local targets = { record.killer }
            if mode == "all" then
                for _, participant in ipairs(recordAssists(record)) do
                    targets[#targets + 1] = participant
                end
            end

            for _, target in ipairs(targets) do
                if target then
                    if target.guid then
                        guids[target.guid] = true
                    end
                    if target.name and target.name ~= "" and target.name ~= "未知" then
                        names[target.name] = true
                    end
                end
            end
        end
    end

    watchlistCache = {
        guids = guids,
        names = names,
    }
    watchlistCacheMode = mode
    watchlistCacheCount = recordCount
    return guids, names
end

local function markerFor(plate)
    if plate.KillRecorderMarker then
        return plate.KillRecorderMarker
    end

    local marker = plate:CreateTexture(nil, "OVERLAY")
    marker:SetTexture(MARKER_TEXTURE)
    marker:SetSize(22, 22)
    marker:SetPoint("TOP", plate, "TOP", 0, -2)
    plate.KillRecorderMarker = marker
    return marker
end

local function alertUnit(unit)
    if not UnitExists(unit) or not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then
        return
    end

    local guid = UnitGUID(unit)
    local name = UnitName(unit)
    local plate = C_NamePlate.GetNamePlateForUnit(unit)
    if plate and plate.KillRecorderMarker then
        plate.KillRecorderMarker:Hide()
    end

    if not WoWForeverKillRecorderDB.settings.alertEnabled or not UnitIsPlayer(unit) then
        return
    end

    local guids, names = watchlist()
    if not guid or (not guids[guid] and not names[name]) then
        return
    end

    if not plate then
        return
    end

    markerFor(plate):Show()

    local current = now()
    if not alertTimes[guid] or current - alertTimes[guid] >= ALERT_COOLDOWN then
        alertTimes[guid] = current
        local deaths, kills, assists = opponentSummary({
            guid = guid,
            name = name,
        })
        local status = {}
        if deaths > 0 then
            status[#status + 1] = string.format("击杀我 %d 次", deaths)
        end
        if assists > 0 then
            status[#status + 1] = string.format("助攻我 %d 次", assists)
        end
        if WoWForeverKillRecorderDB.settings.alertRevengeEnabled and kills > 0 then
            status[#status + 1] = string.format("复仇✓ · 我击杀 %d 次", kills)
        end
        print("[KillRecorder] 标记目标：" .. displayName(name) ..
            (#status > 0 and " | " .. table.concat(status, " | ") or ""))
    end
end

local function hideMarker(unit)
    if not C_NamePlate or not C_NamePlate.GetNamePlateForUnit then
        return
    end

    local plate = C_NamePlate.GetNamePlateForUnit(unit)
    if plate and plate.KillRecorderMarker then
        plate.KillRecorderMarker:Hide()
    end
end

local function refreshNameplateMarkers()
    for i = 1, 40 do
        alertUnit("nameplate" .. i)
    end
    alertUnit("target")
    alertUnit("mouseover")
end

local function updateMode(mode)
    if mode ~= "killer" and mode ~= "all" and mode ~= "off" then
        print("[KillRecorder] 用法：/krec mode killer | all | off")
        return
    end

    WoWForeverKillRecorderDB.settings.mode = mode == "off" and "killer" or mode
    WoWForeverKillRecorderDB.settings.alertEnabled = mode ~= "off"
    refreshNameplateMarkers()
    print(string.format("[KillRecorder] 提醒模式：%s", mode))
end

local function recordSummary(record)
    local killer = record.killer
    local deaths, kills = opponentSummary(killer)
    local killerText = killer and string.format(
        "%s ×%d/%s/%s级%s%s",
        displayName(killer.name),
        deaths,
        killer.class,
        text(killer.level > 0 and killer.level or nil),
        kills > 0 and " | 复仇✓" or "",
        kills > 0 and string.format(" | 我击杀%d次", kills) or ""
    ) or "未知"

    return string.format(
        "[%s] %s | %s - %s | 你%s级 | 击杀者: %s | %s",
        categoryLabel(record.category),
        record.timestamp,
        record.zone,
        record.subzone,
        text(record.playerLevel > 0 and record.playerLevel or nil),
        killerText,
        assistText(record)
    )
end

local function opponentGroups(category)
    local groups = {}
    local records = categoryRecords(category)

    local function addTarget(target, record, role)
        local key = recordTargetKey(target)
        if not key then
            return
        end

        local group = groups[key]
        if not group then
            group = {
                key = key,
                name = text(target.name),
                class = text(target.class),
                level = target.level,
                killerCount = 0,
                assistCount = 0,
                records = {},
            }
            groups[key] = group
        end

        group.name = text(target.name or group.name)
        group.class = text(target.class or group.class)
        group.level = target.level or group.level
        if role == "killer" then
            group.killerCount = group.killerCount + 1
        else
            group.assistCount = group.assistCount + 1
        end
        group.records[#group.records + 1] = {
            record = record,
            role = role,
        }
        if not group.latestTimestamp or record.timestamp > group.latestTimestamp then
            group.latestTimestamp = record.timestamp
        end
    end

    for _, record in ipairs(records) do
        addTarget(record.killer, record, "killer")
        for _, assist in ipairs(recordAssists(record)) do
            addTarget(assist, record, "assist")
        end
    end

    local result = {}
    for _, group in pairs(groups) do
        table.sort(group.records, function(a, b)
            return a.record.timestamp > b.record.timestamp
        end)
        local stats = WoWForeverKillRecorderDB.opponents[group.key]
        if not stats then
            for _, candidate in pairs(WoWForeverKillRecorderDB.opponents) do
                if candidate.name == group.name then
                    if not stats or (candidate.kills or 0) > (stats.kills or 0) then
                        stats = candidate
                    end
                end
            end
        end
        group.deaths = stats and stats.deaths or group.killerCount
        group.kills = stats and stats.kills or 0
        group.assists = stats and stats.assists or group.assistCount
        result[#result + 1] = group
    end

    table.sort(result, function(a, b)
        local aValue
        local bValue
        if opponentSortKey == "deaths" then
            aValue = a.killerCount
            bValue = b.killerCount
        elseif opponentSortKey == "revenge" then
            aValue = a.kills > 0 and 1 or 0
            bValue = b.kills > 0 and 1 or 0
        elseif opponentSortKey == "revengeCount" then
            aValue = a.kills
            bValue = b.kills
        else
            aValue = a.latestTimestamp
            bValue = b.latestTimestamp
        end
        if aValue == bValue then
            return a.name < b.name
        end
        if opponentSortAscending then
            return aValue < bValue
        end
        return aValue > bValue
    end)
    return result
end

local function opponentDetailText(entry, targetKey)
    local record = entry.record
    local others = {}
    if record.killer and recordTargetKey(record.killer) ~= targetKey then
        others[#others + 1] = "击杀者 " .. targetText(record.killer)
    end
    for _, assist in ipairs(recordAssists(record)) do
        if recordTargetKey(assist) ~= targetKey then
            others[#others + 1] = targetText(assist)
        end
    end
    local together = #others > 0 and table.concat(others, "、") or "无其他记录"
    return string.format(
        "%s | %s - %s | %s | 同场：%s",
        entry.role == "killer" and "击杀者" or "助攻",
        record.timestamp,
        record.zone,
        record.subzone,
        together
    )
end

local function clearOpponentRows()
    for _, row in ipairs(opponentRows) do
        row:Hide()
    end
    for _, detail in ipairs(opponentDetailTexts) do
        detail:Hide()
    end
    wipe(opponentRows)
    wipe(opponentDetailTexts)
end

local function ensureOpponentHeaders()
    if #opponentHeaderButtons > 0 then
        return
    end

    local headers = {
        { key = "name", text = "人名", offset = 0, width = 230 },
        { key = "time", text = "最近时间", offset = 230, width = 140 },
        { key = "deaths", text = "击杀我次数", offset = 370, width = 90 },
        { key = "assists", text = "助攻次数", offset = 460, width = 80 },
        { key = "revenge", text = "复仇", offset = 540, width = 70 },
        { key = "revengeCount", text = "复仇次数", offset = 610, width = 90 },
    }

    for _, header in ipairs(headers) do
        local button = CreateFrame("Button", nil, recordsContent)
        button:SetPoint("TOPLEFT", header.offset, 0)
        button:SetSize(header.width, 26)
        button.text = button:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
        button.text:SetAllPoints()
        button.text:SetJustifyH("LEFT")
        button.header = header
        button:SetScript("OnClick", function(self)
            if self.header.key ~= "time"
                and self.header.key ~= "deaths"
                and self.header.key ~= "revenge"
                and self.header.key ~= "revengeCount" then
                return
            end
            if opponentSortKey == self.header.key then
                opponentSortAscending = not opponentSortAscending
            else
                opponentSortKey = self.header.key
                opponentSortAscending = false
            end
            refreshOpponentRecords()
        end)
        opponentHeaderButtons[#opponentHeaderButtons + 1] = button
    end
end

local function refreshOpponentHeaders()
    ensureOpponentHeaders()
    local arrows = {
        time = opponentSortKey == "time" and (opponentSortAscending and " ▲" or " ▼") or "",
        deaths = opponentSortKey == "deaths" and (opponentSortAscending and " ▲" or " ▼") or "",
        revenge = opponentSortKey == "revenge" and (opponentSortAscending and " ▲" or " ▼") or "",
        revengeCount = opponentSortKey == "revengeCount"
            and (opponentSortAscending and " ▲" or " ▼") or "",
    }
    for _, button in ipairs(opponentHeaderButtons) do
        local key = button.header.key
        button.text:SetText(button.header.text .. (arrows[key] or ""))
        button:Show()
    end
end

local function hideOpponentHeaders()
    for _, button in ipairs(opponentHeaderButtons) do
        button:Hide()
    end
end

refreshOpponentRecords = function()
    if not recordsContent then
        return
    end

    recordsText:Hide()
    clearOpponentRows()
    refreshOpponentHeaders()
    local groups = opponentGroups(recordsCategory)
    local y = 30
    local rowIndex = 0
    local detailIndex = 0
    for _, group in ipairs(groups) do
        rowIndex = rowIndex + 1
        local row = opponentRows[rowIndex]
        if not row then
            row = CreateFrame("Button", nil, recordsContent)
            row.text = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
            row.text:SetPoint("TOPLEFT", 0, -2)
            row.text:SetPoint("RIGHT", 0, 0)
            row.text:SetJustifyH("LEFT")
            row:SetScript("OnClick", function(self)
                expandedOpponentKey = expandedOpponentKey == self.opponentKey
                    and nil or self.opponentKey
                refreshOpponentRecords()
            end)
            opponentRows[rowIndex] = row
        end
        row.opponentKey = group.key
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(700)
        row:SetHeight(26)
        row.text:SetText(string.format(
            "%s | %s | %d | %d | %s | %d",
            targetText(group),
            group.latestTimestamp,
            group.killerCount,
            group.assistCount,
            group.kills > 0 and "✓" or "—",
            group.kills
        ))
        row:Show()
        y = y + 30

        if expandedOpponentKey == group.key then
            for _, entry in ipairs(group.records) do
                detailIndex = detailIndex + 1
                local detail = opponentDetailTexts[detailIndex]
                if not detail then
                    detail = recordsContent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
                    detail:SetJustifyH("LEFT")
                    opponentDetailTexts[detailIndex] = detail
                end
                detail:SetPoint("TOPLEFT", 18, -y)
                detail:SetWidth(682)
                detail:SetText("  " .. opponentDetailText(entry, group.key))
                detail:Show()
                y = y + 28
            end
        end
    end
    recordsContent:SetHeight(math.max(24, y))
end

local function refreshDeathRecords()
    hideOpponentHeaders()
    clearOpponentRows()
    recordsText:Show()
    local records = categoryRecords(recordsCategory)
    local lines = {}
    for index = 1, #records do
        lines[#lines + 1] = recordSummary(records[index])
    end

    recordsText:SetText(#lines > 0 and table.concat(lines, "\n") or "暂无记录。")
    local height = math.max(24, #lines * 32)
    recordsText:SetHeight(height)
    if recordsContent then
        recordsContent:SetHeight(height)
    end
end

local function refreshRecords()
    if not recordsText then
        return
    end
    if recordsView == "people" then
        refreshOpponentRecords()
    else
        refreshDeathRecords()
    end
end

local function showRecords(category, view)
    if not recordsFrame then
        recordsFrame = CreateFrame("Frame", "WoWForeverKillRecorderRecords", UIParent, "BasicFrameTemplateWithInset")
        recordsFrame:SetSize(760, 500)
        recordsFrame:SetPoint("CENTER")
        recordsFrame:SetFrameStrata("DIALOG")
        recordsFrame:SetMovable(true)
        recordsFrame:EnableMouse(true)
        recordsFrame:RegisterForDrag("LeftButton")
        recordsFrame:SetScript("OnDragStart", recordsFrame.StartMoving)
        recordsFrame:SetScript("OnDragStop", recordsFrame.StopMovingOrSizing)
        recordsFrame.TitleText:SetText("死亡记录器")

        local battleButton = CreateFrame("Button", nil, recordsFrame, "UIPanelButtonTemplate")
        battleButton:SetSize(100, 24)
        battleButton:SetPoint("TOPLEFT", 16, -38)
        battleButton:SetText("战场")
        battleButton:SetScript("OnClick", function()
            recordsCategory = "battleground"
            recordsView = "records"
            refreshRecords()
        end)

        local outdoorButton = CreateFrame("Button", nil, recordsFrame, "UIPanelButtonTemplate")
        outdoorButton:SetSize(100, 24)
        outdoorButton:SetPoint("LEFT", battleButton, "RIGHT", 8, 0)
        outdoorButton:SetText("野外")
        outdoorButton:SetScript("OnClick", function()
            recordsCategory = "outdoor"
            recordsView = "records"
            refreshRecords()
        end)

        local peopleButton = CreateFrame("Button", nil, recordsFrame, "UIPanelButtonTemplate")
        peopleButton:SetSize(100, 24)
        peopleButton:SetPoint("LEFT", outdoorButton, "RIGHT", 8, 0)
        peopleButton:SetText("击杀统计")
        peopleButton:SetScript("OnClick", function()
            recordsCategory = "all"
            recordsView = "people"
            expandedOpponentKey = nil
            refreshRecords()
        end)

        local scroll = CreateFrame("ScrollFrame", nil, recordsFrame, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 16, -72)
        scroll:SetPoint("BOTTOMRIGHT", -32, 16)

        local content = CreateFrame("Frame", nil, scroll)
        content:SetWidth(700)
        content:SetHeight(24)
        recordsContent = content
        scroll:SetScrollChild(content)

        recordsText = content:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        recordsText:SetPoint("TOPLEFT")
        recordsText:SetWidth(700)
        recordsText:SetJustifyH("LEFT")
        recordsText:SetJustifyV("TOP")
    end

    recordsCategory = category or recordsCategory or "all"
    recordsView = view or recordsView
    refreshRecords()
    recordsFrame:Show()
end

local function openSettings()
    createSettings()
    if settingsCategory and Settings.OpenToCategory then
        Settings.OpenToCategory(settingsCategory:GetID())
    end
end

local function createMinimapButton()
    local button = CreateFrame("Button", "WoWForeverKillRecorderMinimapButton", Minimap)
    button:SetSize(32, 32)
    button:SetPoint("TOPLEFT", Minimap, "TOPLEFT", -4, -4)
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:SetNormalTexture("Interface\\Icons\\INV_Misc_Book_09")
    button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
    button:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then
            showRecords("all")
        else
            openSettings()
        end
    end)
    button:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("死亡记录器")
        GameTooltip:AddLine("左键：打开设置", 1, 1, 1)
        GameTooltip:AddLine("右键：查看记录", 1, 1, 1)
        GameTooltip:Show()
    end)
    button:SetScript("OnLeave", GameTooltip_Hide)
end

createSettings = function()
    if settingsCategory or not Settings then
        return
    end

    settingsCategory = Settings.RegisterVerticalLayoutCategory("死亡记录器")

    local alertSetting = Settings.RegisterAddOnSetting(
        settingsCategory,
        ADDON_NAME .. "_AlertEnabled",
        "alertEnabled",
        WoWForeverKillRecorderDB.settings,
        Settings.VarType.Boolean,
        "姓名板提醒总开关",
        true
    )
    alertSetting:SetValueChangedCallback(refreshNameplateMarkers)
    Settings.CreateCheckbox(
        settingsCategory,
        alertSetting,
        "再次遇到历史目标时，在姓名板上显示骷髅标记并提醒一次。"
    )

    local revengeSetting = Settings.RegisterAddOnSetting(
        settingsCategory,
        ADDON_NAME .. "_AlertRevengeEnabled",
        "alertRevengeEnabled",
        WoWForeverKillRecorderDB.settings,
        Settings.VarType.Boolean,
        "显示复仇状态",
        true
    )
    Settings.CreateCheckbox(
        settingsCategory,
        revengeSetting,
        "目标曾经击杀你或助攻过你时，额外显示其击杀/助攻次数和复仇结果。"
    )

    local modeSetting = Settings.RegisterAddOnSetting(
        settingsCategory,
        ADDON_NAME .. "_Mode",
        "mode",
        WoWForeverKillRecorderDB.settings,
        Settings.VarType.String,
        "姓名板提醒对象",
        "killer"
    )
    modeSetting:SetValueChangedCallback(refreshNameplateMarkers)
    local modeOptions = Settings.CreateControlTextContainer()
    modeOptions:Add("killer", "仅击杀者", "只标记曾经真正击杀过你的玩家，战场推荐。")
    modeOptions:Add("all", "击杀者和参与者", "同时标记死亡记录中的其他参与者，可能产生更多提醒。")
    Settings.CreateDropdown(
        settingsCategory,
        modeSetting,
        function()
            return modeOptions:GetData()
        end,
        "提醒对象"
    )

    local assistSetting = Settings.RegisterAddOnSetting(
        settingsCategory,
        ADDON_NAME .. "_RecordBattlegroundAssists",
        "recordBattlegroundAssists",
        WoWForeverKillRecorderDB.settings,
        Settings.VarType.Boolean,
        "战场记录：助攻",
        false
    )
    Settings.CreateCheckbox(
        settingsCategory,
        assistSetting,
        "默认关闭：战场只保存击杀者；开启后最多保存 5 名助攻玩家。野外始终最多保存 5 名助攻玩家。"
    )

    Settings.RegisterAddOnCategory(settingsCategory)
end

local function recordDeath()
    refreshVisibleUnits()

    local location = currentLocation()
    local category, instanceType = currentCategory()
    local observedParticipants = collectParticipants()
    local killer = observedParticipants[1]
    local participants = {}
    if killer then
        participants[1] = killer
    end
    if category ~= "battleground"
        or WoWForeverKillRecorderDB.settings.recordBattlegroundAssists then
        for index = 2, math.min(#observedParticipants, MAX_ASSISTS + 1) do
            participants[#participants + 1] = observedParticipants[index]
        end
    end
    local assists = {}
    for index, participant in ipairs(participants) do
        if index > 1 then
            assists[#assists + 1] = participant
        end
    end
    local record = {
        timestamp = date("%Y-%m-%d %H:%M:%S"),
        category = category,
        instanceType = instanceType,
        zone = location.zone,
        subzone = location.subzone,
        playerLevel = UnitLevel("player") or 0,
        killer = killer,
        participants = participants,
        assists = assists,
    }

    table.insert(WoWForeverKillRecorderDB.records[category], 1, record)
    registerOpponentDeath(killer)
    for _, assist in ipairs(assists) do
        registerOpponentAssist(assist)
    end
    watchlistCache = nil
    if recordsFrame and recordsFrame:IsShown() then
        refreshRecords()
    end

    if killer then
        local deaths, kills = opponentSummary(killer)
        print(string.format(
            "[KillRecorder] 你在 %s%s 被 %s ×%d（%s，%s级）击杀%s，参与者 %d 人。",
            location.zone,
            location.subzone ~= "未知" and " - " .. location.subzone or "",
            displayName(killer.name),
            deaths,
            killer.class,
            text(killer.level > 0 and killer.level or nil),
            kills > 0 and "，复仇✓，我已击杀他 " .. kills .. " 次" or "",
            #assists
        ))
        print("[KillRecorder] " .. assistText(record))
    else
        print("[KillRecorder] 已记录死亡，但未能从最近战斗事件解析击杀者。")
    end
end

local function printRecord(record, index)
    local killer = record.killer
    print(string.format(
        "[KillRecorder] #%d %s | %s - %s | 你 %s 级",
        index,
        record.timestamp,
        record.zone,
        record.subzone,
        text(record.playerLevel > 0 and record.playerLevel or nil)
    ))

    if killer then
        local deaths, kills = opponentSummary(killer)
        print(string.format(
            "  击杀者: %s ×%d | %s | %s级%s%s",
            displayName(killer.name),
            deaths,
            killer.class,
            text(killer.level > 0 and killer.level or nil),
            kills > 0 and " | 复仇✓" or "",
            kills > 0 and string.format(" | 我击杀%d次", kills) or ""
        ))
    end

    local assists = recordAssists(record)
    for _, participant in ipairs(assists) do
        local level = participant.level or 0
        print(string.format(
            "  助攻: %s | %s | %s级",
            displayName(participant.name),
            text(participant.class),
            text(level > 0 and level or nil)
        ))
    end
    if #assists == 0 then
        print("  助攻: 无")
    end
end

local function printRecords(category)
    local records = categoryRecords(category)
    if #records == 0 then
        print("[KillRecorder] 暂无" .. categoryLabel(category) .. "记录。")
        return
    end

    for index = 1, math.min(20, #records) do
        printRecord(records[index], index)
    end

    if #records > 20 then
        print(string.format("[KillRecorder] 仅显示最近 20 条；本地共保存 %d 条。", #records))
    end
end

local function handleCommand(message)
    local command = string.lower(message or "")

    if command == "clear" then
        WoWForeverKillRecorderDB.records = {
            battleground = {},
            outdoor = {},
        }
        alertTimes = {}
        WoWForeverKillRecorderDB.opponents = {}
        WoWForeverKillRecorderDB.opponentsVersion = OPPONENT_STATS_VERSION
        watchlistCache = nil
        refreshNameplateMarkers()
        refreshRecords()
        print("[KillRecorder] 已清空死亡记录。")
        return
    end

    if command == "clear bg" or command == "clear battleground" then
        WoWForeverKillRecorderDB.records.battleground = {}
        alertTimes = {}
        rebuildOpponentStats(true)
        watchlistCache = nil
        refreshNameplateMarkers()
        refreshRecords()
        print("[KillRecorder] 已清空战场记录。")
        return
    end

    if command == "clear outdoor" then
        WoWForeverKillRecorderDB.records.outdoor = {}
        alertTimes = {}
        rebuildOpponentStats(true)
        watchlistCache = nil
        refreshNameplateMarkers()
        refreshRecords()
        print("[KillRecorder] 已清空野外记录。")
        return
    end

    if command == "records" or command == "records all" then
        showRecords("all", "records")
        return
    end

    if command == "records bg" or command == "records battleground" then
        showRecords("battleground", "records")
        return
    end

    if command == "records outdoor" then
        showRecords("outdoor", "records")
        return
    end

    if command:match("^mode") then
        updateMode(command:match("^mode%s+(%S+)"))
        return
    end

    if command == "alert on" or command == "alert off" then
        WoWForeverKillRecorderDB.settings.alertEnabled = command == "alert on"
        refreshNameplateMarkers()
        print("[KillRecorder] 姓名板提醒：" ..
            (WoWForeverKillRecorderDB.settings.alertEnabled and "开启" or "关闭"))
        return
    end

    if command == "list" then
        local category = currentCategory()
        printRecords(category)
        return
    end

    local records = categoryRecords("all")
    if records[1] then
        printRecord(records[1], 1)
    else
        print("[KillRecorder] 暂无死亡记录。")
    end
end

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_DEAD")
frame:RegisterEvent("PLAYER_TARGET_CHANGED")
frame:RegisterEvent("PLAYER_FOCUS_CHANGED")
frame:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
frame:RegisterEvent("GROUP_ROSTER_UPDATE")
frame:RegisterEvent("NAME_PLATE_UNIT_ADDED")
frame:RegisterEvent("NAME_PLATE_UNIT_REMOVED")
frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")

frame:SetScript("OnEvent", function(_, event, ...)
    if event == "PLAYER_LOGIN" then
        playerGUID = UnitGUID("player")
        refreshVisibleUnits()
        initializeOpponentStats()
        createSettings()
        createMinimapButton()
        return
    end

    if event == "PLAYER_DEAD" then
        recordDeath()
        return
    end

    if event == "NAME_PLATE_UNIT_ADDED" then
        alertUnit(...)
        return
    end

    if event == "NAME_PLATE_UNIT_REMOVED" then
        hideMarker(...)
        return
    end

    if event == "COMBAT_LOG_EVENT_UNFILTERED" then
        local _, subEvent, _, sourceGUID, sourceName, sourceFlags, _, destGUID, destName =
            CombatLogGetCurrentEventInfo()

        if subEvent == "PARTY_KILL"
            and sourceGUID == playerGUID
            and destGUID
            and GetPlayerInfoByGUID(destGUID) then
            registerOpponentKill(destGUID, destName)
            if recordsFrame and recordsFrame:IsShown() then
                refreshRecords()
            end
            return
        end

        if playerGUID and destGUID == playerGUID and (
            subEvent == "SWING_DAMAGE"
            or subEvent == "SPELL_DAMAGE"
            or subEvent == "SPELL_PERIODIC_DAMAGE"
            or subEvent == "RANGE_DAMAGE"
            or subEvent == "DAMAGE_SPLIT"
        ) then
            refreshVisibleUnits()
            rememberDamage(sourceGUID, sourceName, sourceFlags)
        end

        return
    end

    refreshVisibleUnits()
    if event == "PLAYER_TARGET_CHANGED" or event == "UPDATE_MOUSEOVER_UNIT" then
        alertUnit(event == "PLAYER_TARGET_CHANGED" and "target" or "mouseover")
    end
end)

SLASH_KILLRECORDER1 = "/krec"
SlashCmdList.KILLRECORDER = handleCommand
