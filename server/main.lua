-- ============================================================
--  server/main.lua
--  Wires the NUI data contract to the backend modules through
--  ox_lib callbacks. Every callback receives the invoking source,
--  resolves the framework player, and delegates to a module.
-- ============================================================

-- Resolve the player object for a callback source, or nil.
local function getPlayer(src)
    return Bridge.GetPlayer(src)
end

-- Lazily make sure the player has a personal account.
local function bootstrapCitizen(player)
    local citizenid = Bridge.GetCitizenId(player)
    Accounts.EnsurePersonal(citizenid, Bridge.GetName(player))
    return citizenid
end

-- --------------------------------------------------------------------------
--  BOOTSTRAP — everything the UI needs in one round-trip
-- --------------------------------------------------------------------------
lib.callback.register('bankui:getData', function(src)
    local player = getPlayer(src)
    if not player then return nil end
    local citizenid = bootstrapCitizen(player)

    -- personal account (live bank balance)
    local personalRow = Accounts.GetPersonalRow(citizenid)
    local personalAccounts = {}
    if personalRow then
        personalAccounts[#personalAccounts + 1] = {
            id = personalRow.id,
            name = personalRow.name,
            accountNumber = personalRow.account_number,
            balance = Accounts.GetBalance(personalRow),
            type = 'personal',
        }
    end

    -- shared / business accounts (owner or invited member)
    local sharedAccounts, businessAccounts = {}, {}
    for _, acc in ipairs(Accounts.GetSharedForCitizen(citizenid)) do
        -- Stale-job filter: if this is a JOB:* business account, skip it here
        -- entirely. The CURRENT job's business account is added below by the
        -- dedicated job-account path; that prevents stale bankui_members rows
        -- from a previous employer (e.g. player was police boss → switched to
        -- ambulance → MRPD account would still leak in via GetSharedForCitizen).
        local isJobOwned = type(acc.owner) == 'string' and acc.owner:sub(1, 4) == 'JOB:'
        if acc.type == 'business' and isJobOwned then
            goto continue
        end
        local entry = {
            id = acc.id,
            name = acc.name,
            accountNumber = acc.account_number,
            balance = acc.balance or 0,
            type = acc.type,
            isOwner = acc.owner == citizenid,
            members = Accounts.GetMembers(acc),
        }
        if acc.type == 'business' then
            businessAccounts[#businessAccounts + 1] = entry
        else
            sharedAccounts[#sharedAccounts + 1] = entry
        end
        ::continue::
    end

    -- Job-owned business account (auto-created on first access; the player's
    -- own membership row is also auto-inserted with empty perms — the boss
    -- grants permissions later via the UI).
    local job = Bridge.GetJob(player)
    if job then
        local jobAcc = Accounts.EnsureJobAccount(job.name, job.label)
        if jobAcc then
            Accounts.EnsureJobMember(jobAcc, player)
            businessAccounts[#businessAccounts + 1] = {
                id = jobAcc.id,
                name = jobAcc.name,
                accountNumber = jobAcc.account_number,
                balance = jobAcc.balance or 0,
                type = 'business',
                isOwner = job.isBoss,
                isJob = true,
                members = Accounts.GetMembers(jobAcc),
            }
        end
    end

    -- Build the list of account numbers the player can see history for:
    -- their personal + every shared / business account in the merged lists.
    local accountNumbers = {}
    if personalRow then accountNumbers[#accountNumbers + 1] = personalRow.account_number end
    for _, a in ipairs(sharedAccounts) do accountNumbers[#accountNumbers + 1] = a.accountNumber end
    for _, a in ipairs(businessAccounts) do accountNumbers[#accountNumbers + 1] = a.accountNumber end

    local transactions = {}
    if #accountNumbers > 0 then
        -- Build the IN(?) placeholder list dynamically.
        local placeholders = {}
        for i = 1, #accountNumbers do placeholders[i] = '?' end
        local sql = ([[
            SELECT t.*, a.name AS account_name
            FROM bankui_transactions t
            LEFT JOIN bankui_accounts a ON a.account_number = t.account_number
            WHERE t.account_number IN (%s)
            ORDER BY t.created_at DESC
            LIMIT 100
        ]]):format(table.concat(placeholders, ','))
        transactions = MySQL.query.await(sql, accountNumbers) or {}
    end

    return {
        player = {
            citizenid = citizenid,
            name = Bridge.GetName(player),
            cash = Bridge.GetMoney(player, 'cash'),
            bank = Bridge.GetMoney(player, 'bank'),
            job = job,
        },
        personalAccounts = personalAccounts,
        sharedAccounts = sharedAccounts,
        businessAccounts = businessAccounts,
        transactions = transactions,
        invoices = (function()
            -- player + job business (if any) — so business invoices show up too
            local ids = { citizenid }
            if job then ids[#ids + 1] = 'JOB:' .. job.name end
            return Invoices.GetForIdentifiers(ids)
        end)(),
        config = {
            roles = Config.Roles,
            ownerRole = Config.OwnerRole,
            permissions = Config.Permissions,
        },
    }
end)

-- --------------------------------------------------------------------------
--  Account lookup (for the transfer/add-member auto-search box)
-- --------------------------------------------------------------------------
lib.callback.register('bankui:lookup', function(src, query)
    if not query or query == '' then return nil end
    local q = tostring(query):gsub('^%s+', ''):gsub('%s+$', '')

    -- Short pure-numeric query is treated as a FiveM server source ID. This
    -- is what the "Kullanıcı ID" field in the transfer modal accepts — type 1
    -- to send to the player with source 1, etc. Bounded to 4 digits since no
    -- legitimate server has more than 9999 slots and our citizenid prefixes
    -- always include non-digits.
    if q:match('^%d+$') and #q <= 4 then
        local found = Bridge.FindBySource(q)
        if found then
            local personal = Accounts.GetPersonalRow(found.citizenid)
            return {
                citizenid = found.citizenid,
                name = found.name,
                accountNumber = personal and personal.account_number or nil,
            }
        end
        -- numeric but no such source — fall through, no other handler will
        -- match a 1-2 digit string anyway
        return nil
    end

    if #q < 3 then return nil end

    -- by account number first
    local acc = Accounts.GetByNumber(q)
    if acc then
        local char = Bridge.FindCharacter(acc.owner)
        return { citizenid = acc.owner, name = char and char.name or acc.owner, accountNumber = acc.account_number }
    end
    -- by citizenid
    local char = Bridge.FindCharacter(q)
    if char then
        local personal = Accounts.GetPersonalRow(char.citizenid)
        return {
            citizenid = char.citizenid,
            name = char.name,
            accountNumber = personal and personal.account_number or nil,
        }
    end
    return nil
end)

-- --------------------------------------------------------------------------
--  Generic helper: run a module action, notify the player, return result
-- --------------------------------------------------------------------------
local function action(src, fn)
    local player = getPlayer(src)
    if not player then return { ok = false, message = 'Oyuncu bulunamadı' } end
    local ok, message = fn(player)
    if message then
        Bridge.Notify(src, message, ok and 'success' or 'error', ok and 'Banka' or 'Hata')
    end
    return { ok = ok == true, message = message }
end

-- --------------------------------------------------------------------------
--  MONEY MOVEMENT
-- --------------------------------------------------------------------------
lib.callback.register('bankui:deposit', function(src, data)
    return action(src, function(player)
        return Transfers.Deposit(player, data.accountNumber, data.amount)
    end)
end)

lib.callback.register('bankui:withdraw', function(src, data)
    return action(src, function(player)
        return Transfers.Withdraw(player, data.accountNumber, data.amount)
    end)
end)

lib.callback.register('bankui:transfer', function(src, data)
    return action(src, function(player)
        return Transfers.Transfer(player, data.fromNumber, data.toNumber, data.amount, data.description)
    end)
end)

-- --------------------------------------------------------------------------
--  SHARED / BUSINESS ACCOUNTS
-- --------------------------------------------------------------------------
lib.callback.register('bankui:createSharedAccount', function(src, data)
    return action(src, function(player)
        local number, err = Accounts.CreateShared(player, data.name, data.type)
        if not number then return false, err end
        return true, ('Hesap oluşturuldu (%s)'):format(number)
    end)
end)

lib.callback.register('bankui:addMember', function(src, data)
    return action(src, function(player)
        local acc = Accounts.GetByNumber(data.accountNumber)
        if not acc then return false, 'Hesap bulunamadı' end
        if not Accounts.HasPermission(acc, Bridge.GetCitizenId(player), 'members') then
            return false, 'Üye ekleme yetkiniz yok'
        end
        local ok, res = Accounts.AddMember(acc, data.citizenid, data.role)
        if not ok then return false, res end
        return true, ('%s hesaba eklendi'):format(res)
    end)
end)

lib.callback.register('bankui:removeMember', function(src, data)
    return action(src, function(player)
        local acc = Accounts.GetByNumber(data.accountNumber)
        if not acc then return false, 'Hesap bulunamadı' end
        if not Accounts.HasPermission(acc, Bridge.GetCitizenId(player), 'members') then
            return false, 'Üye çıkarma yetkiniz yok'
        end
        local ok, err = Accounts.RemoveMember(acc, data.citizenid)
        if not ok then return false, err end
        return true, 'Üye çıkarıldı'
    end)
end)

lib.callback.register('bankui:updatePermissions', function(src, data)
    return action(src, function(player)
        local acc = Accounts.GetByNumber(data.accountNumber)
        if not acc then return false, 'Hesap bulunamadı' end
        if not Accounts.HasPermission(acc, Bridge.GetCitizenId(player), 'members') then
            return false, 'Yetki değiştirme izniniz yok'
        end
        local ok, err = Accounts.UpdatePermissions(acc, data.citizenid, data.role, data.permissions)
        if not ok then return false, err or 'Güncellenemedi' end
        return true, 'Yetkiler güncellendi'
    end)
end)

lib.callback.register('bankui:transferOwnership', function(src, data)
    return action(src, function(player)
        local acc = Accounts.GetByNumber(data.accountNumber)
        if not acc then return false, 'Hesap bulunamadı' end
        local citizenid = Bridge.GetCitizenId(player)
        if acc.owner ~= citizenid then
            return false, 'Sadece mevcut sahip hesabı devredebilir'
        end
        local ok, err = Accounts.TransferOwnership(acc, data.newOwner, data.prevOwnerRole)
        if not ok then return false, err end
        return true, 'Hesap devredildi'
    end)
end)

-- --------------------------------------------------------------------------
--  INVOICES
-- --------------------------------------------------------------------------
lib.callback.register('bankui:sendInvoice', function(src, data)
    return action(src, function(player)
        return Invoices.Send(player, data.receiver, data.amount, data.description, data.dueDays, data.senderType)
    end)
end)

lib.callback.register('bankui:payInvoice', function(src, data)
    return action(src, function(player)
        return Invoices.Pay(player, data.invoiceId, data.fromNumber)
    end)
end)

lib.callback.register('bankui:deleteInvoice', function(src, data)
    return action(src, function(player)
        return Invoices.Delete(player, data.invoiceId)
    end)
end)

-- --------------------------------------------------------------------------
--  /faturakes
--  Yetkili çalışan veya patron, mevcut iş hesabı adına fatura kesmek için
--  bankayı "kurumsal fatura kes" modunda açar. Yetki: boss otomatik (job
--  grade isBoss) veya bankui_members.permissions içinde 'invoice'/'all'.
-- --------------------------------------------------------------------------
RegisterCommand('faturakes', function(src)
    local player = getPlayer(src)
    if not player then return end

    local job = Bridge.GetJob(player)
    if not job then
        Bridge.Notify(src, 'Aktif bir işiniz yok', 'error', 'Fatura')
        return
    end

    -- İş hesabı ilk açılışta otomatik oluşur; burada yoksa hemen oluştur ki
    -- boss /faturakes'i bankayı hiç açmadan da kullanabilsin.
    local jobAcc = Accounts.GetJobAccount(job.name) or Accounts.EnsureJobAccount(job.name, job.label)
    if not jobAcc then
        Bridge.Notify(src, 'İş hesabı bulunamadı', 'error', 'Fatura')
        return
    end

    local citizenid = Bridge.GetCitizenId(player)
    if not Accounts.HasPermission(jobAcc, citizenid, 'invoice') then
        Bridge.Notify(src, 'Kurumsal fatura kesme yetkiniz yok', 'error', 'Fatura')
        return
    end

    -- 'invoice-only' modu UI'nin geri kalanını render etmez; sadece Fatura
    -- Kes modalı görünür. Player modalı kapatınca panel komple kapanır.
    TriggerClientEvent('bankui:client:openWithIntent', src, {
        mode = 'invoice-only',
        intent = 'invoice-create-business',
    })
end, false)
