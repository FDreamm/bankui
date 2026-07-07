-- ============================================================
--  server/accounts.lua
--  Personal + shared/business account logic.
--
--  Money model
--  -----------
--  * Personal account balance  = the player's FRAMEWORK bank money
--    (read live, never duplicated in our tables). We only keep a
--    bankui_accounts row so the personal account has an account number
--    other players can transfer to.
--  * Shared / business balance  = stored in bankui_accounts.balance.
-- ============================================================

Accounts = {}

-- Default permission sets per role -----------------------------------------
local ROLE_PERMS = {
    ['Sahip']      = { 'all' },
    ['Yönetici']   = { 'view', 'transfer', 'invoice', 'delete_invoice', 'members' },
    ['Muhasebeci'] = { 'view', 'transfer', 'invoice' },
    ['Çalışan']    = { 'view' },
}

function Accounts.DefaultPermsForRole(role)
    return ROLE_PERMS[role] or { 'view' }
end

-- Encode/decode permission lists (stored as JSON in LONGTEXT) ---------------
local function encodePerms(perms) return json.encode(perms or {}) end
local function decodePerms(raw)
    if not raw or raw == '' then return {} end
    local ok, decoded = pcall(json.decode, raw)
    return ok and decoded or {}
end

-- --------------------------------------------------------------------------
--  PERSONAL ACCOUNTS
-- --------------------------------------------------------------------------

-- Make sure the citizen has a personal account row; returns its number.
function Accounts.EnsurePersonal(citizenid, ownerName)
    local row = MySQL.single.await(
        "SELECT account_number FROM bankui_accounts WHERE owner = ? AND type = 'personal' LIMIT 1",
        { citizenid })
    if row then return row.account_number end

    local number = Utils.GenerateAccountNumber()
    MySQL.insert.await(
        "INSERT INTO bankui_accounts (account_number, owner, name, type, balance) VALUES (?, ?, ?, 'personal', 0)",
        { number, citizenid, Config.PersonalAccountName })
    return number
end

function Accounts.GetByNumber(accountNumber)
    return MySQL.single.await(
        'SELECT * FROM bankui_accounts WHERE account_number = ? LIMIT 1', { accountNumber })
end

function Accounts.GetPersonalRow(citizenid)
    return MySQL.single.await(
        "SELECT * FROM bankui_accounts WHERE owner = ? AND type = 'personal' LIMIT 1", { citizenid })
end

-- --------------------------------------------------------------------------
--  BALANCE HELPERS  (route to framework bank for personal, DB for shared)
-- --------------------------------------------------------------------------

-- Read the current balance backing an account number.
function Accounts.GetBalance(accountRow)
    if not accountRow then return 0 end
    if accountRow.type == 'personal' then
        local player = Bridge.GetPlayerByCitizenId(accountRow.owner)
        if player then
            return Bridge.GetMoney(player, 'bank')
        end
        -- offline: read from the framework players table money JSON
        local bank = MySQL.scalar.await(
            "SELECT JSON_EXTRACT(money, '$.bank') FROM players WHERE citizenid = ? LIMIT 1",
            { accountRow.owner })
        return math.floor(tonumber(bank) or 0)
    end
    return accountRow.balance or 0
end

-- Credit (add) money to an account. Returns true on success.
function Accounts.Credit(accountRow, amount, reason)
    if not accountRow or amount <= 0 then return false end
    if accountRow.type == 'personal' then
        local player = Bridge.GetPlayerByCitizenId(accountRow.owner)
        if player then
            Bridge.AddMoney(player, 'bank', amount, reason)
            return true
        end
        -- offline bank top-up via players.money JSON
        MySQL.update.await(
            "UPDATE players SET money = JSON_SET(money, '$.bank', JSON_EXTRACT(money, '$.bank') + ?) WHERE citizenid = ?",
            { amount, accountRow.owner })
        return true
    end
    MySQL.update.await(
        'UPDATE bankui_accounts SET balance = balance + ? WHERE account_number = ?',
        { amount, accountRow.account_number })
    return true
end

-- Debit (remove) money from an account. Returns true only if funds suffice.
function Accounts.Debit(accountRow, amount, reason)
    if not accountRow or amount <= 0 then return false end
    if accountRow.type == 'personal' then
        local player = Bridge.GetPlayerByCitizenId(accountRow.owner)
        if player then
            if Bridge.GetMoney(player, 'bank') < amount then return false end
            Bridge.RemoveMoney(player, 'bank', amount, reason)
            return true
        end
        local bank = MySQL.scalar.await(
            "SELECT JSON_EXTRACT(money, '$.bank') FROM players WHERE citizenid = ? LIMIT 1",
            { accountRow.owner })
        bank = math.floor(tonumber(bank) or 0)
        if bank < amount then return false end
        MySQL.update.await(
            "UPDATE players SET money = JSON_SET(money, '$.bank', JSON_EXTRACT(money, '$.bank') - ?) WHERE citizenid = ?",
            { amount, accountRow.owner })
        return true
    end
    -- shared/business: atomic conditional update
    local affected = MySQL.update.await(
        'UPDATE bankui_accounts SET balance = balance - ? WHERE account_number = ? AND balance >= ?',
        { amount, accountRow.account_number, amount })
    return (affected or 0) > 0
end

-- --------------------------------------------------------------------------
--  MEMBERSHIP / SHARED ACCOUNTS
-- --------------------------------------------------------------------------

-- Helper: is this a job-owned business account? (owner = 'JOB:<jobname>')
local function isJobAccount(accountRow)
    return accountRow
        and accountRow.type == 'business'
        and type(accountRow.owner) == 'string'
        and accountRow.owner:sub(1, 4) == 'JOB:'
end

local function jobNameFromOwner(owner) return owner and owner:sub(5) or nil end

-- Does citizen have permission on a shared/business account?
-- - personal/shared: owner has 'all'; members get whatever is in bankui_members.
-- - business (job-owned): the BOSS grade always has implicit 'all'. Everyone
--   else with the matching job is auto-registered in bankui_members on
--   bootstrap (EnsureJobMember) with empty perms, and gets ONLY what the boss
--   explicitly grants them via bankui:updatePermissions. They cannot transact
--   on the job account until the boss gives them 'view'/'transfer' etc.
function Accounts.HasPermission(accountRow, citizenid, perm)
    if not accountRow then return false end

    if isJobAccount(accountRow) then
        local jobName = jobNameFromOwner(accountRow.owner)
        local player = Bridge.GetPlayerByCitizenId(citizenid)
        if not player then return false end
        local job = Bridge.GetJob(player)
        if not job or job.name ~= jobName then return false end
        if job.isBoss then return true end
        -- fall through to bankui_members check below
    elseif accountRow.owner == citizenid then
        return true
    end

    -- Standard permission lookup via the membership table. Job members hit this
    -- path too (boss returned early above).
    local member = MySQL.single.await(
        'SELECT permissions FROM bankui_members WHERE account_number = ? AND citizenid = ? LIMIT 1',
        { accountRow.account_number, citizenid })
    if not member then return false end
    local perms = decodePerms(member.permissions)
    for _, p in ipairs(perms) do
        if p == 'all' or p == perm then return true end
    end
    return false
end

-- List members of a shared / business account.
-- - shared: owner (synthetic row, always 'all') + every bankui_members entry.
-- - business (job-owned): every bankui_members entry PLUS any online players
--   currently holding the job who don't have a member row yet. The synthetic
--   row makes them visible to the boss so permissions can be granted before
--   the worker even opens the bank.
function Accounts.GetMembers(accountRow)
    local out = {}
    local seen = {}

    if not isJobAccount(accountRow) then
        -- owner synthetic row
        local owner = Bridge.FindCharacter(accountRow.owner)
        out[#out + 1] = {
            citizenid = accountRow.owner,
            name = owner and owner.name or accountRow.owner,
            role = Config.OwnerRole,
            permissions = { 'all' },
        }
        seen[accountRow.owner] = true
    end

    local rows = MySQL.query.await(
        'SELECT citizenid, name, role, permissions FROM bankui_members WHERE account_number = ?',
        { accountRow.account_number }) or {}
    for _, m in ipairs(rows) do
        out[#out + 1] = {
            citizenid = m.citizenid,
            name = m.name,
            role = m.role,
            permissions = decodePerms(m.permissions),
        }
        seen[m.citizenid] = true
    end

    -- Online-job-holder enumeration: add synthetic rows for players who are
    -- online with the matching job but haven't opened the bank yet (so no
    -- bankui_members row exists). They show in the list with an empty perm
    -- set; granting perms upserts the real row via UpdatePermissions.
    if isJobAccount(accountRow) then
        local jobName = jobNameFromOwner(accountRow.owner)
        local players = (GetPlayers and GetPlayers()) or {}
        for _, src in ipairs(players) do
            local p = Bridge.GetPlayer(tonumber(src))
            if p then
                local job = Bridge.GetJob(p)
                if job and job.name == jobName then
                    local cid = Bridge.GetCitizenId(p)
                    if not seen[cid] then
                        out[#out + 1] = {
                            citizenid = cid,
                            name = Bridge.GetName(p),
                            role = job.isBoss and 'Patron' or 'Çalışan',
                            permissions = job.isBoss and { 'all' } or {},
                        }
                        seen[cid] = true
                    end
                end
            end
        end
    end

    return out
end

-- --------------------------------------------------------------------------
--  JOB-OWNED BUSINESS ACCOUNTS
-- --------------------------------------------------------------------------

-- Ensure a business account exists for the given job. Auto-created the first
-- time any member of that job opens the bank UI. Returns the row.
function Accounts.EnsureJobAccount(jobName, jobLabel)
    local owner = 'JOB:' .. jobName
    local row = MySQL.single.await(
        "SELECT * FROM bankui_accounts WHERE owner = ? AND type = 'business' LIMIT 1",
        { owner })
    if row then return row end
    local number = Utils.GenerateAccountNumber()
    MySQL.insert.await(
        "INSERT INTO bankui_accounts (account_number, owner, name, type, balance) VALUES (?, ?, ?, 'business', 0)",
        { number, owner, jobLabel or jobName })
    return MySQL.single.await(
        "SELECT * FROM bankui_accounts WHERE owner = ? AND type = 'business' LIMIT 1",
        { owner })
end

-- Fetch the business account row for the given job (no auto-create). Returns
-- nil if not present.
function Accounts.GetJobAccount(jobName)
    return MySQL.single.await(
        "SELECT * FROM bankui_accounts WHERE owner = ? AND type = 'business' LIMIT 1",
        { 'JOB:' .. jobName })
end

-- Register an online job-holder in the membership table for their job's
-- business account. Idempotent — only inserts if missing. Workers start with
-- NO permissions; the boss grants them later via bankui:updatePermissions.
-- The boss row is also tracked so the members list always shows them; their
-- 'all' permission is implicit (see HasPermission) but we still store it so
-- editing UIs reflect the real source of truth.
function Accounts.EnsureJobMember(accountRow, player)
    if not accountRow or not player then return end
    local citizenid = Bridge.GetCitizenId(player)
    local job = Bridge.GetJob(player)
    if not job then return end
    local name = Bridge.GetName(player)

    if job.isBoss then
        -- Boss: ALWAYS force role='Patron' and permissions=['all']. This is the
        -- fix for the "yetkin yok" bug — if EnsureJobMember had previously
        -- written empty perms when the player wasn't yet boss, that empty
        -- record stuck because the old ON DUPLICATE clause didn't touch
        -- permissions. We must update permissions so the role flip propagates.
        MySQL.insert.await([[
            INSERT INTO bankui_members (account_number, citizenid, name, role, permissions)
            VALUES (?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE
                name = VALUES(name),
                role = VALUES(role),
                permissions = VALUES(permissions)
        ]], { accountRow.account_number, citizenid, name, 'Patron', encodePerms({ 'all' }) })
    else
        -- Worker: insert with empty perms if missing; KEEP whatever the boss
        -- already granted on subsequent bootstraps. Only the name is refreshed
        -- (in case the player switched characters).
        MySQL.insert.await([[
            INSERT INTO bankui_members (account_number, citizenid, name, role, permissions)
            VALUES (?, ?, ?, ?, ?)
            ON DUPLICATE KEY UPDATE name = VALUES(name)
        ]], { accountRow.account_number, citizenid, name, 'Çalışan', encodePerms({}) })
    end
end

-- Transfer ownership of a SHARED account to one of its members. The previous
-- owner is converted to a regular member (default 'Çalışan'/no perms) so the
-- account keeps its membership graph. Job-owned business accounts cannot be
-- transferred this way (they belong to the job, not a person).
function Accounts.TransferOwnership(accountRow, newOwnerCitizenId, prevOwnerRole)
    if isJobAccount(accountRow) then
        return false, 'İş hesabı devredilemez'
    end
    if accountRow.type == 'personal' then
        return false, 'Bireysel hesap devredilemez'
    end
    if accountRow.owner == newOwnerCitizenId then
        return false, 'Yeni sahip mevcut sahip ile aynı'
    end
    -- new owner must already be a member
    local member = MySQL.single.await(
        'SELECT 1 FROM bankui_members WHERE account_number = ? AND citizenid = ? LIMIT 1',
        { accountRow.account_number, newOwnerCitizenId })
    if not member then
        return false, 'Yeni sahip hesabın üyesi değil'
    end
    local prevOwner = accountRow.owner
    local prevName = Bridge.FindCharacter(prevOwner)
    local prevDisplay = prevName and prevName.name or prevOwner

    -- 1) bump the account row to the new owner
    MySQL.update.await(
        'UPDATE bankui_accounts SET owner = ? WHERE account_number = ?',
        { newOwnerCitizenId, accountRow.account_number })
    -- 2) the new owner is no longer a member (members table is for non-owners)
    MySQL.update.await(
        'DELETE FROM bankui_members WHERE account_number = ? AND citizenid = ?',
        { accountRow.account_number, newOwnerCitizenId })
    -- 3) the previous owner becomes a regular member with whatever role caller chose
    local role = prevOwnerRole or 'Çalışan'
    local perms = encodePerms(Accounts.DefaultPermsForRole(role))
    MySQL.insert.await([[
        INSERT INTO bankui_members (account_number, citizenid, name, role, permissions)
        VALUES (?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE role = VALUES(role), permissions = VALUES(permissions), name = VALUES(name)
    ]], { accountRow.account_number, prevOwner, prevDisplay, role, perms })
    return true
end

-- All shared/business accounts a citizen owns OR is a member of.
function Accounts.GetSharedForCitizen(citizenid)
    return MySQL.query.await([[
        SELECT a.* FROM bankui_accounts a
        WHERE a.type IN ('shared','business') AND a.owner = ?
        UNION
        SELECT a.* FROM bankui_accounts a
        INNER JOIN bankui_members m ON m.account_number = a.account_number
        WHERE a.type IN ('shared','business') AND m.citizenid = ?
    ]], { citizenid, citizenid }) or {}
end

-- Create a new shared/business account owned by the player.
-- Returns account_number or nil, errorMessage.
function Accounts.CreateShared(player, name, accType)
    local citizenid = Bridge.GetCitizenId(player)
    accType = (accType == 'business') and 'business' or 'shared'

    local owned = MySQL.scalar.await(
        "SELECT COUNT(*) FROM bankui_accounts WHERE owner = ? AND type IN ('shared','business')",
        { citizenid }) or 0
    if owned >= (Config.MaxSharedAccounts or 3) then
        return nil, ('En fazla %d ortak hesap açabilirsiniz'):format(Config.MaxSharedAccounts or 3)
    end

    local fee = Config.SharedAccountCreationFee or 0
    if fee > 0 then
        if Bridge.GetMoney(player, 'bank') < fee then
            return nil, 'Hesap açma ücreti için yeterli bakiye yok'
        end
        Bridge.RemoveMoney(player, 'bank', fee, 'bankui:create-account')
    end

    local number = Utils.GenerateAccountNumber()
    MySQL.insert.await(
        'INSERT INTO bankui_accounts (account_number, owner, name, type, balance) VALUES (?, ?, ?, ?, 0)',
        { number, citizenid, name, accType })
    return number
end

-- Add a member to a shared account.
-- IMPORTANT: rejects duplicates explicitly. The old version did
-- `ON DUPLICATE KEY UPDATE role = VALUES(role), permissions = VALUES(permissions)`
-- which silently OVERWROTE any permissions the boss had already granted —
-- "re-adding" the same person via the Üye Ekle button wiped them back to the
-- role's default perm set. Now you have to use Yönet → Yetki Düzenle to
-- change an existing member; AddMember strictly creates.
function Accounts.AddMember(accountRow, citizenid, role)
    local character = Bridge.FindCharacter(citizenid)
    if not character then return false, 'Kullanıcı bulunamadı' end
    if character.citizenid == accountRow.owner then
        return false, 'Sahip zaten hesabın üyesidir'
    end
    local existing = MySQL.scalar.await(
        'SELECT 1 FROM bankui_members WHERE account_number = ? AND citizenid = ? LIMIT 1',
        { accountRow.account_number, character.citizenid })
    if existing then
        return false, 'Bu kişi zaten hesabın üyesi'
    end
    role = role or 'Çalışan'
    local perms = encodePerms(Accounts.DefaultPermsForRole(role))
    MySQL.insert.await([[
        INSERT INTO bankui_members (account_number, citizenid, name, role, permissions)
        VALUES (?, ?, ?, ?, ?)
    ]], { accountRow.account_number, character.citizenid, character.name, role, perms })
    return true, character.name
end

function Accounts.RemoveMember(accountRow, citizenid)
    if citizenid == accountRow.owner then return false, 'Sahip hesaptan çıkarılamaz' end
    MySQL.update.await(
        'DELETE FROM bankui_members WHERE account_number = ? AND citizenid = ?',
        { accountRow.account_number, citizenid })
    return true
end

-- UPSERT permissions. The previous straight UPDATE returned `affected = 0`
-- whenever the target didn't have a bankui_members row yet (e.g. boss wants
-- to grant perms to a worker who just got the job but hasn't opened the bank
-- yet) — UI saw "Güncellenemedi" and the grant silently dropped. We INSERT
-- (looking up the player's name on the fly) and overwrite role + permissions
-- on conflict.
function Accounts.UpdatePermissions(accountRow, citizenid, role, permissions)
    if citizenid == accountRow.owner then return false, 'Sahip yetkileri değiştirilemez' end
    local perms = encodePerms(permissions or Accounts.DefaultPermsForRole(role))
    role = role or 'Çalışan'

    -- Resolve a display name (online or via the players table). Falls back to
    -- the citizenid string if neither lookup hits — the row is still created.
    local character = Bridge.FindCharacter(citizenid)
    local name = character and character.name or citizenid

    MySQL.insert.await([[
        INSERT INTO bankui_members (account_number, citizenid, name, role, permissions)
        VALUES (?, ?, ?, ?, ?)
        ON DUPLICATE KEY UPDATE
            name = VALUES(name),
            role = VALUES(role),
            permissions = VALUES(permissions)
    ]], { accountRow.account_number, citizenid, name, role, perms })
    return true
end
