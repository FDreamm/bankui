-- ============================================================
--  bridge/server.lua
--  Unified server-side framework API. Supports qbx_core and qb-core.
--  Money 'cash' is synced with ox_inventory automatically by both
--  frameworks, so we use the standard player money functions.
-- ============================================================

Bridge = {}

local QBX, QB

if Framework == 'qbx' then
    QBX = exports.qbx_core
elseif Framework == 'qb' then
    QB = exports['qb-core']:GetCoreObject()
end

-- Return the framework player object for a server id, or nil.
function Bridge.GetPlayer(src)
    if Framework == 'qbx' then
        return QBX:GetPlayer(src)
    else
        return QB.Functions.GetPlayer(src)
    end
end

-- Return the framework player object for a citizenid, or nil (online only).
function Bridge.GetPlayerByCitizenId(cid)
    if Framework == 'qbx' then
        return QBX:GetPlayerByCitizenId(cid)
    else
        return QB.Functions.GetPlayerByCitizenId(cid)
    end
end

function Bridge.GetCitizenId(player)
    return player.PlayerData.citizenid
end

function Bridge.GetName(player)
    local ci = player.PlayerData.charinfo
    if ci then
        return ('%s %s'):format(ci.firstname or '', ci.lastname or ''):gsub('^%s+', '')
    end
    return player.PlayerData.name or 'Bilinmeyen'
end

-- Return the player's current job as a unified table, or nil for "unemployed".
-- Frameworks vary in how they expose the boss flag and grade level — we
-- accept several shapes so a config quirk doesn't silently lock the boss out
-- of the UI:
--   * qb-core / qbx_core: `job.grade = { level, isboss }`
--   * older configs:      `job.grade` is a number and `job.isboss` lives next to it
--   * some forks store `isboss` as 1 / "1" / "true" instead of a Lua boolean
local function truthy(v)
    return v == true or v == 1 or v == '1' or v == 'true' or v == 'yes'
end

-- Is this player an admin/god of the framework? Used as a UI override so that
-- staff testing the bank get full boss-level access on whatever job they hold
-- without having to be on the actual boss grade of that job.
function Bridge.IsAdmin(player)
    if not player or not player.PlayerData then return false end
    local perm = player.PlayerData.permission
    if perm == 'admin' or perm == 'god' or perm == 'superadmin' then return true end
    -- qbx_core flag
    if truthy(player.PlayerData.isStaff) then return true end
    return false
end

function Bridge.GetJob(player)
    local pd = player and player.PlayerData
    local j = pd and pd.job
    if not j or not j.name or j.name == 'unemployed' or j.name == '' then return nil end

    local grade = j.grade
    local gradeLevel, gradeIsBoss
    if type(grade) == 'table' then
        gradeLevel = grade.level
        gradeIsBoss = grade.isboss
    else
        -- flat number / string — boss flag would live on the job itself
        gradeLevel = grade
        gradeIsBoss = nil
    end

    -- Boss if any of the common fields is truthy. Admin/god permission is also
    -- treated as boss so staff can test the permission-management UI without
    -- having to /setjob themselves to the top grade.
    local isBoss = truthy(gradeIsBoss) or truthy(j.isboss) or truthy(j.isBoss)
        or Bridge.IsAdmin(player)

    return {
        name = j.name,
        label = j.label or j.name,
        grade = tonumber(gradeLevel) or 0,
        isBoss = isBoss,
    }
end

function Bridge.GetSourceId(player)
    return player.PlayerData.source
end

-- moneyType: 'cash' | 'bank'
function Bridge.GetMoney(player, moneyType)
    return player.PlayerData.money[moneyType] or 0
end

function Bridge.AddMoney(player, moneyType, amount, reason)
    return player.Functions.AddMoney(moneyType, amount, reason or 'bankui')
end

function Bridge.RemoveMoney(player, moneyType, amount, reason)
    return player.Functions.RemoveMoney(moneyType, amount, reason or 'bankui')
end

-- Look up a character by citizenid OR by short numeric server source ID.
-- Returns { citizenid, name } or nil. Offline lookup supported for citizenids.
--
-- The source-ID branch lets every flow that resolves a target (üye ekle,
-- hesap devri, fatura kes, transfer) accept the player's in-game ID — typing
-- "5" finds the player at source 5. Citizenids in qb/qbx are always
-- alphanumeric, so a 1-4 digit string can only ever be a source ID and we
-- can short-circuit before hitting MySQL.
function Bridge.FindCharacter(query)
    if not query then return nil end
    local q = tostring(query)

    if q:match('^%d+$') and #q <= 4 then
        local p = Bridge.GetPlayer(tonumber(q))
        if p then
            return { citizenid = Bridge.GetCitizenId(p), name = Bridge.GetName(p) }
        end
        return nil
    end

    local player = Bridge.GetPlayerByCitizenId(q)
    if player then
        return { citizenid = q, name = Bridge.GetName(player) }
    end
    local row = MySQL.single.await(
        'SELECT citizenid, charinfo FROM players WHERE citizenid = ? LIMIT 1', { q })
    if not row then return nil end
    local ci = row.charinfo and json.decode(row.charinfo) or nil
    local name = ci and ('%s %s'):format(ci.firstname or '', ci.lastname or '') or row.citizenid
    return { citizenid = row.citizenid, name = name }
end

-- Look up a character by their FiveM server source ID (the number from the
-- /players list, 1..). Returns { citizenid, name, source } or nil.
function Bridge.FindBySource(srcId)
    local n = tonumber(srcId)
    if not n then return nil end
    local player = Bridge.GetPlayer(n)
    if not player then return nil end
    return {
        citizenid = Bridge.GetCitizenId(player),
        name = Bridge.GetName(player),
        source = n,
    }
end

-- Notify a client through ox_lib.
function Bridge.Notify(src, message, ntype, title)
    TriggerClientEvent('bankui:client:notify', src, {
        title = title,
        description = message,
        type = ntype or 'inform',
    })
end
