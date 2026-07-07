-- ============================================================
--  server/exports.lua
--  qb-banking compatible export surface. Lets third-party scripts
--  that target qb-banking talk to bankui without changes:
--
--    exports['bankui']:GetAccount('police')
--    exports['bankui']:AddMoney('police', 5000, 'reward')
--    exports['bankui']:GetAccountBalance(citizenid)
--
--  "account" semantics (matches qb-banking):
--    * job/gang name  ('police', 'ballas')  → business account (JOB:* / GANG:*)
--    * citizenid                            → personal account
--    * raw account_number                   → direct row by number
--
--  Resolution tries account_number → JOB: → GANG: → personal in that order.
--  For the money-mutating exports we auto-create a JOB:* account if no match
--  is found and the caller looks like they meant a job (string, not numeric)
--  — qb-banking's AddMoney implicitly creates the row too, so dependent
--  scripts (jails, paychecks, robbery rewards) keep working out of the box.
-- ============================================================

local function isJobLike(account)
    if type(account) ~= 'string' then return false end
    if account:match('^%d+$') then return false end  -- account_number-ish
    if account:sub(1, 4) == 'JOB:' then return false end
    if account:sub(1, 5) == 'GANG:' then return false end
    return true
end

-- Look up an existing GANG:<name> business account row, or nil.
local function getGangAccount(gangName)
    return MySQL.single.await(
        "SELECT * FROM bankui_accounts WHERE owner = ? AND type = 'business' LIMIT 1",
        { 'GANG:' .. gangName })
end

-- Create the GANG:<name> business account if missing, return the row.
local function ensureGangAccount(gangName, label)
    local row = getGangAccount(gangName)
    if row then return row end
    local number = Utils.GenerateAccountNumber()
    MySQL.insert.await(
        "INSERT INTO bankui_accounts (account_number, owner, name, type, balance) VALUES (?, ?, ?, 'business', 0)",
        { number, 'GANG:' .. gangName, label or gangName })
    return getGangAccount(gangName)
end

-- Resolve a qb-banking-style identifier to a bankui_accounts row, or nil.
local function resolveAccount(account)
    if account == nil then return nil end
    account = tostring(account)
    if account == '' then return nil end

    local row = Accounts.GetByNumber(account)
    if row then return row end

    row = Accounts.GetJobAccount(account)
    if row then return row end

    row = getGangAccount(account)
    if row then return row end

    row = Accounts.GetPersonalRow(account)
    if row then return row end

    return nil
end

-- ============================================================
--  EXPORTS
-- ============================================================

-- Return the raw account row (or nil). Same shape as bankui_accounts.
exports('GetAccount', function(account)
    return resolveAccount(account)
end)

-- Return the live balance for an account. 0 if not found.
exports('GetAccountBalance', function(account)
    local row = resolveAccount(account)
    if not row then return 0 end
    return Accounts.GetBalance(row)
end)

-- Credit an account. If the account doesn't exist and the name looks like a
-- job, auto-create the JOB:* business account (qb-banking parity).
exports('AddMoney', function(account, amount, reason)
    amount = tonumber(amount) or 0
    if amount <= 0 then return false end

    local row = resolveAccount(account)
    if not row and isJobLike(account) then
        row = Accounts.EnsureJobAccount(account, account)
    end
    if not row then return false end

    if not Accounts.Credit(row, amount, reason or 'qb-banking-export') then
        return false
    end
    Utils.LogTransaction(
        row.account_number, 'in', amount,
        reason or 'Sistem yatırma', 'Sistem', 'Sistem'
    )
    return true
end)

-- Debit an account. Returns false if account missing or balance insufficient.
exports('RemoveMoney', function(account, amount, reason)
    amount = tonumber(amount) or 0
    if amount <= 0 then return false end

    local row = resolveAccount(account)
    if not row then return false end

    if not Accounts.Debit(row, amount, reason or 'qb-banking-export') then
        return false
    end
    Utils.LogTransaction(
        row.account_number, 'out', amount,
        reason or 'Sistem çekim', 'Sistem', 'Sistem'
    )
    return true
end)

-- Create a job-owned business account. Idempotent. Optional starting balance.
exports('CreateJobAccount', function(account, amount)
    if not account or account == '' then return false end
    local row = Accounts.EnsureJobAccount(account, account)
    if not row then return false end
    amount = tonumber(amount) or 0
    if amount > 0 then
        Accounts.Credit(row, amount, 'qb-banking-export:create')
        Utils.LogTransaction(
            row.account_number, 'in', amount,
            'Açılış bakiyesi', 'Sistem', 'Sistem'
        )
    end
    return true
end)

-- Create a gang-owned business account. Idempotent. Optional starting balance.
-- Gangs use a GANG:* prefix so they cannot collide with JOB:* of the same name.
exports('CreateGangAccount', function(account, amount)
    if not account or account == '' then return false end
    local row = ensureGangAccount(account, account)
    if not row then return false end
    amount = tonumber(amount) or 0
    if amount > 0 then
        Accounts.Credit(row, amount, 'qb-banking-export:create')
        Utils.LogTransaction(
            row.account_number, 'in', amount,
            'Açılış bakiyesi', 'Sistem', 'Sistem'
        )
    end
    return true
end)

-- Remove a JOB:* / GANG:* / shared account by name or number. Personal
-- accounts are protected — deleting them would corrupt the framework bank
-- mapping, so we explicitly reject those.
exports('RemoveBankAccount', function(account)
    local row = resolveAccount(account)
    if not row then return false end
    if row.type == 'personal' then return false end
    MySQL.update.await(
        'DELETE FROM bankui_accounts WHERE account_number = ?',
        { row.account_number })
    MySQL.update.await(
        'DELETE FROM bankui_members WHERE account_number = ?',
        { row.account_number })
    MySQL.update.await(
        'DELETE FROM bankui_transactions WHERE account_number = ?',
        { row.account_number })
    return true
end)

-- ============================================================
--  Extra parity helpers
--  Not in every qb-banking fork but common in user scripts; cheap to expose.
-- ============================================================

-- Direct numeric lookup. qb-banking sometimes ships this as GetAccountByNumber.
exports('GetAccountByNumber', function(accountNumber)
    return Accounts.GetByNumber(accountNumber)
end)

-- Boolean existence probe (avoids forcing callers to compare against nil).
exports('AccountExists', function(account)
    return resolveAccount(account) ~= nil
end)

-- ============================================================
--  Renewed-Banking compatible exports
--
--  Naming is camelCase (matches the upstream Renewed-Banking surface) so it
--  doesn't collide with the qb-banking PascalCase set above. Both can be used
--  side by side; third-party scripts pick whichever they were written for.
--
--  Account model parity:
--    * Renewed treats account IDs as flat strings ('police', 'mechanic',
--      'tax', citizenid). We map them through the same resolveAccount as the
--      qb-banking surface, so anything reachable there is reachable here too.
--    * Renewed `addAccount('police', 'org')` is the equivalent of our
--      EnsureJobAccount. `addAccount('citytax', 'shared')` lands on a
--      system-owned shared row (SYS:* prefix) since no player owns it.
-- ============================================================

local function resolveSystemSharedAccount(account)
    return MySQL.single.await(
        "SELECT * FROM bankui_accounts WHERE owner = ? LIMIT 1",
        { 'SYS:' .. account })
end

local function ensureSystemSharedAccount(account, label)
    local row = resolveSystemSharedAccount(account)
    if row then return row end
    local number = Utils.GenerateAccountNumber()
    MySQL.insert.await(
        "INSERT INTO bankui_accounts (account_number, owner, name, type, balance) VALUES (?, ?, ?, 'shared', 0)",
        { number, 'SYS:' .. account, label or account })
    return resolveSystemSharedAccount(account)
end

-- Resolve an identifier with Renewed-style fallback to SYS:* shared rows.
local function resolveAccountRenewed(account)
    if account == nil then return nil end
    account = tostring(account)
    local row = resolveAccount(account)
    if row then return row end
    return resolveSystemSharedAccount(account)
end

-- getAccount(account) → row or nil
exports('getAccount', function(account)
    return resolveAccountRenewed(account)
end)

-- getAccountMoney(account) → number
exports('getAccountMoney', function(account)
    local row = resolveAccountRenewed(account)
    if not row then return 0 end
    return Accounts.GetBalance(row)
end)

-- addAccountMoney(account, amount) → boolean
-- Renewed auto-creates the org/shared account on first deposit, so we do
-- the same: missing account → auto-create as a JOB:* business account.
exports('addAccountMoney', function(account, amount)
    amount = tonumber(amount) or 0
    if amount <= 0 then return false end
    local row = resolveAccountRenewed(account)
    if not row and isJobLike(account) then
        row = Accounts.EnsureJobAccount(account, account)
    end
    if not row then return false end
    if not Accounts.Credit(row, amount, 'renewed-banking') then return false end
    Utils.LogTransaction(
        row.account_number, 'in', amount,
        'Sistem yatırma', 'Sistem', 'Sistem'
    )
    return true
end)

-- removeAccountMoney(account, amount) → boolean
exports('removeAccountMoney', function(account, amount)
    amount = tonumber(amount) or 0
    if amount <= 0 then return false end
    local row = resolveAccountRenewed(account)
    if not row then return false end
    if not Accounts.Debit(row, amount, 'renewed-banking') then return false end
    Utils.LogTransaction(
        row.account_number, 'out', amount,
        'Sistem çekim', 'Sistem', 'Sistem'
    )
    return true
end)

-- handleTransaction(account, title, amount, message, issuer, receiver, type, transactionType)
-- Renewed uses this as a pure logging call; it does NOT move money. Scripts
-- that mutate balance call addAccountMoney/removeAccountMoney first and then
-- handleTransaction for the audit row. We mirror that — only log, don't
-- touch the balance.
exports('handleTransaction', function(account, title, amount, message, issuer, receiver, txType, _txKind)
    local row = resolveAccountRenewed(account)
    if not row then return false end
    amount = tonumber(amount) or 0
    if amount <= 0 then return false end

    -- Normalize Renewed type tags onto our column set.
    local mapped = 'in'
    if txType == 'withdraw' or txType == 'remove' then
        mapped = 'withdraw'
    elseif txType == 'deposit' or txType == 'add' then
        mapped = 'deposit'
    elseif txType == 'transfer' then
        -- direction is ambiguous from these params; treat as 'in' if receiver
        -- matches this account name, else 'out'.
        mapped = (receiver and tostring(receiver) == account) and 'in' or 'out'
    end

    Utils.LogTransaction(
        row.account_number, mapped, amount,
        message or title or 'İşlem',
        receiver or issuer or 'Sistem',
        issuer or 'Sistem'
    )
    return true
end)

-- addAccount(account, type) → boolean
-- type: 'org' (job/company) | 'shared' (system-owned shared pool) | anything
-- else falls through to shared. Idempotent.
exports('addAccount', function(account, accType)
    if not account or account == '' then return false end
    accType = accType or 'shared'
    if accType == 'org' or accType == 'business' or accType == 'job' then
        return Accounts.EnsureJobAccount(account, account) ~= nil
    end
    if accType == 'gang' then
        return ensureGangAccount(account, account) ~= nil
    end
    return ensureSystemSharedAccount(account, account) ~= nil
end)

-- addCash(source, amount) → boolean
-- Adds physical cash to the player at `source`.
exports('addCash', function(source, amount)
    amount = tonumber(amount) or 0
    if amount <= 0 then return false end
    local player = Bridge.GetPlayer(tonumber(source))
    if not player then return false end
    Bridge.AddMoney(player, 'cash', amount, 'renewed-banking')
    return true
end)

-- removeCash(source, amount) → boolean
exports('removeCash', function(source, amount)
    amount = tonumber(amount) or 0
    if amount <= 0 then return false end
    local player = Bridge.GetPlayer(tonumber(source))
    if not player then return false end
    if Bridge.GetMoney(player, 'cash') < amount then return false end
    Bridge.RemoveMoney(player, 'cash', amount, 'renewed-banking')
    return true
end)

-- getAccountTransactions(account) → list of bankui_transactions rows
exports('getAccountTransactions', function(account)
    local row = resolveAccountRenewed(account)
    if not row then return {} end
    return MySQL.query.await(
        'SELECT * FROM bankui_transactions WHERE account_number = ? ORDER BY created_at DESC LIMIT 200',
        { row.account_number }) or {}
end)

-- createAccount(citizenid, accountName, balance) → boolean
-- Renewed variant for player-named accounts. We create a 'shared' row owned
-- by the given citizenid so the player sees it in their Ortak Hesaplar tab.
exports('createAccount', function(citizenid, accountName, balance)
    if not citizenid or not accountName then return false end
    balance = tonumber(balance) or 0

    local existing = MySQL.scalar.await(
        "SELECT 1 FROM bankui_accounts WHERE owner = ? AND name = ? AND type = 'shared' LIMIT 1",
        { citizenid, accountName })
    if existing then return false end

    local number = Utils.GenerateAccountNumber()
    MySQL.insert.await(
        "INSERT INTO bankui_accounts (account_number, owner, name, type, balance) VALUES (?, ?, ?, 'shared', ?)",
        { number, citizenid, accountName, balance })
    if balance > 0 then
        Utils.LogTransaction(number, 'in', balance, 'Açılış bakiyesi', 'Sistem', 'Sistem')
    end
    return true
end)

-- removeAccount(account) → boolean
-- Renewed name for what qb-banking calls RemoveBankAccount.
exports('removeAccount', function(account)
    local row = resolveAccountRenewed(account)
    if not row then return false end
    if row.type == 'personal' then return false end
    MySQL.update.await(
        'DELETE FROM bankui_accounts WHERE account_number = ?',
        { row.account_number })
    MySQL.update.await(
        'DELETE FROM bankui_members WHERE account_number = ?',
        { row.account_number })
    MySQL.update.await(
        'DELETE FROM bankui_transactions WHERE account_number = ?',
        { row.account_number })
    return true
end)

-- ============================================================
--  INVOICES — server-side invoice creation surface
--
--  Used by external scripts (lb-tablet billing flow, automated systems, etc.)
--  to drop a pending invoice into bankui without going through the
--  player-driven Invoices.Send path. The caller is trusted to have already
--  verified the actor's job + permission to bill.
-- ============================================================

-- CreateJobInvoice(jobName, jobLabel, receiverCitizenId, amount, description, dueDays)
-- Creates a pending invoice whose sender is JOB:<jobName>. Returns
-- ok (bool), invoiceNoOrErr (string).
exports('CreateJobInvoice', function(jobName, jobLabel, receiverCitizenId, amount, description, dueDays)
    return Invoices.SendFromJob(jobName, jobLabel, receiverCitizenId, amount, description, dueDays)
end)
