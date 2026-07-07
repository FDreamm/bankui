-- ============================================================
--  server/invoices.lua
--  Create, pay, and delete invoices between citizens.
-- ============================================================

Invoices = {}

-- Generate a unique invoice number: FTR-2024-001
local function nextInvoiceNo()
    local year = os.date('%Y')
    local prefix = Config.Invoice.prefix or 'FTR'
    for _ = 1, 25 do
        local n = math.random(1, 999)
        local no = ('%s-%s-%03d'):format(prefix, year, n)
        local exists = MySQL.scalar.await(
            'SELECT 1 FROM bankui_invoices WHERE invoice_no = ?', { no })
        if not exists then return no end
    end
    return ('%s-%s-%d'):format(prefix, year, math.random(1000, 999999))
end

-- Notify the receiver about a freshly created pending invoice. Handles both
-- citizen receivers (single push) and JOB:* receivers (broadcast to that
-- job's online players).
local function notifyNewInvoice(receiverId, senderName, amount, isBusiness)
    local pushPayload = {
        senderName = senderName,
        amount     = amount,
        isBusiness = isBusiness and true or false,
    }
    local notifyMsg = ('%s size $%d tutarında fatura kesti'):format(senderName, amount)

    if type(receiverId) == 'string' and receiverId:sub(1, 4) == 'JOB:' then
        local jobName = receiverId:sub(5)
        for _, sid in ipairs(GetPlayers()) do
            local p = Bridge.GetPlayer(tonumber(sid))
            if p then
                local job = Bridge.GetJob(p)
                if job and job.name == jobName then
                    Bridge.Notify(tonumber(sid), notifyMsg, 'inform', 'Yeni Fatura')
                    TriggerClientEvent('bankui_phone:newInvoice', tonumber(sid), pushPayload)
                end
            end
        end
    else
        local recvPlayer = Bridge.GetPlayerByCitizenId(receiverId)
        if recvPlayer then
            local sid = Bridge.GetSourceId(recvPlayer)
            Bridge.Notify(sid, notifyMsg, 'inform', 'Yeni Fatura')
            TriggerClientEvent('bankui_phone:newInvoice', sid, pushPayload)
        end
    end
end

-- Build the invoice lists the UI needs for a citizen.
-- Returns { received = {...}, sent = {...} }
function Invoices.GetForCitizen(citizenid)
    return Invoices.GetForIdentifiers({ citizenid })
end

-- Same as GetForCitizen but accepts any list of identifiers — citizenids AND
-- JOB:<jobname> strings. Used by the bootstrap so business invoices for the
-- player's job land in the same payload.
function Invoices.GetForIdentifiers(ids)
    if not ids or #ids == 0 then return { received = {}, sent = {} } end
    local placeholders = {}
    for i = 1, #ids do placeholders[i] = '?' end
    local inList = table.concat(placeholders, ',')

    local recvSql = ('SELECT * FROM bankui_invoices WHERE receiver IN (%s) ORDER BY created_at DESC LIMIT 200'):format(inList)
    local sentSql = ('SELECT * FROM bankui_invoices WHERE sender IN (%s) ORDER BY created_at DESC LIMIT 200'):format(inList)
    -- oxmysql doesn't mutate the params list, but use copies anyway to be safe.
    local recvArgs, sentArgs = {}, {}
    for i, v in ipairs(ids) do recvArgs[i] = v; sentArgs[i] = v end
    local received = MySQL.query.await(recvSql, recvArgs) or {}
    local sent = MySQL.query.await(sentSql, sentArgs) or {}

    -- Resolve receiver names for sent invoices:
    for _, row in ipairs(sent) do
        local char = Bridge.FindCharacter(row.receiver)
        row.receiver_name = char and char.name or row.receiver
    end

    return { received = received, sent = sent }
end

-- Create / send an invoice from player -> receiver citizenid.
-- senderType: nil | 'personal' (default) | 'business'
--   'business': sender = 'JOB:<jobname>' and sender_name = job.label. The
--   player must hold the job AND have the 'invoice' permission on the job
--   business account (boss is implicit). Storing JOB:* as sender is what
--   routes the payment back to the corporate account in Invoices.Pay and
--   makes the invoice show up in the business "Gönderilen" list.
function Invoices.Send(player, receiverQuery, amount, description, dueDays, senderType)
    amount = Utils.SanitizeAmount(amount)
    if not amount then return false, 'Geçersiz tutar' end
    if amount > (Config.Invoice.maxAmount or 1000000) then
        return false, 'Tutar çok yüksek'
    end

    local receiver = Bridge.FindCharacter(receiverQuery)
    if not receiver then return false, 'Alıcı bulunamadı' end

    local senderCid = Bridge.GetCitizenId(player)
    if receiver.citizenid == senderCid then
        return false, 'Kendinize fatura kesemezsiniz'
    end

    -- Resolve the sender identifier shape based on context. Business
    -- invoices route through JOB:<name>; personal invoices stay as citizenid.
    local senderId, senderName
    if senderType == 'business' then
        local job = Bridge.GetJob(player)
        if not job then return false, 'Aktif bir işiniz yok' end
        local jobAcc = Accounts.GetJobAccount(job.name) or Accounts.EnsureJobAccount(job.name, job.label)
        if not jobAcc then return false, 'İş hesabı bulunamadı' end
        if not Accounts.HasPermission(jobAcc, senderCid, 'invoice') then
            return false, 'Kurumsal fatura kesme yetkiniz yok'
        end
        senderId = 'JOB:' .. job.name
        senderName = job.label or job.name
    else
        senderId = senderCid
        senderName = Bridge.GetName(player)
    end

    local no = nextInvoiceNo()
    local due = Utils.DueDate(tonumber(dueDays) or Config.Invoice.defaultDueDays or 14)

    MySQL.insert.await([[
        INSERT INTO bankui_invoices
            (invoice_no, sender, sender_name, receiver, amount, description, status, due_date)
        VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
    ]], { no, senderId, senderName, receiver.citizenid, amount, description, due })

    notifyNewInvoice(receiver.citizenid, senderName, amount, senderType == 'business')
    return true, ('Fatura gönderildi (%s)'):format(no)
end

-- Server-side invoice creation for non-bankui scripts (e.g. lb-tablet billing
-- flow). No player object / permission check — caller is expected to have
-- already verified the actor has the job + permission to bill. Sender is
-- ALWAYS a JOB:* identifier, so payment routes into the job's society account.
--
-- Returns: ok (bool), invoiceNoOrErr (string)
function Invoices.SendFromJob(jobName, jobLabel, receiverCitizenId, amount, description, dueDays)
    if not jobName or jobName == '' then return false, 'İş bulunamadı' end
    amount = Utils.SanitizeAmount(amount)
    if not amount then return false, 'Geçersiz tutar' end
    if amount > (Config.Invoice.maxAmount or 1000000) then
        return false, 'Tutar çok yüksek'
    end

    local receiver = Bridge.FindCharacter(receiverCitizenId)
    if not receiver then return false, 'Alıcı bulunamadı' end

    -- Ensure the job's society account exists so the payment can be credited.
    Accounts.EnsureJobAccount(jobName, jobLabel or jobName)

    local senderId = 'JOB:' .. jobName
    local senderName = jobLabel or jobName
    local no = nextInvoiceNo()
    local due = Utils.DueDate(tonumber(dueDays) or Config.Invoice.defaultDueDays or 14)

    MySQL.insert.await([[
        INSERT INTO bankui_invoices
            (invoice_no, sender, sender_name, receiver, amount, description, status, due_date)
        VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
    ]], { no, senderId, senderName, receiver.citizenid, amount, description or senderName, due })

    notifyNewInvoice(receiver.citizenid, senderName, amount, true)
    return true, no
end

-- Resolve the "receiver" of an invoice to whether the calling player can act
-- on it. Personal invoices: receiver must match citizenid. Business invoices
-- (receiver = 'JOB:xxx'): player must hold that job; boss or 'invoice' perm
-- needed to pay.
local function canActOnReceiver(player, invoice, perm)
    local citizenid = Bridge.GetCitizenId(player)
    if invoice.receiver == citizenid then return true end
    if type(invoice.receiver) == 'string' and invoice.receiver:sub(1, 4) == 'JOB:' then
        local jobName = invoice.receiver:sub(5)
        local job = Bridge.GetJob(player)
        if not job or job.name ~= jobName then return false end
        if job.isBoss then return true end
        local acc = Accounts.GetJobAccount(jobName)
        if not acc then return false end
        return Accounts.HasPermission(acc, citizenid, perm or 'invoice')
    end
    return false
end

-- Pay an invoice. Money is taken from the payer's chosen account
-- (default personal, or the job business account for business invoices) and
-- credited to the sender's account.
function Invoices.Pay(player, invoiceId, fromNumber)
    local citizenid = Bridge.GetCitizenId(player)
    local inv = MySQL.single.await(
        'SELECT * FROM bankui_invoices WHERE id = ? LIMIT 1', { invoiceId })
    if not inv then return false, 'Fatura bulunamadı' end
    if not canActOnReceiver(player, inv, 'transfer') then
        return false, 'Bu faturayı ödeme yetkiniz yok'
    end
    if inv.status == 'paid' then return false, 'Fatura zaten ödenmiş' end

    -- source account: caller's choice, else default. For business invoices the
    -- default is the job business account; for personal invoices it's the
    -- caller's personal account.
    local fromAcc
    if fromNumber and fromNumber ~= '' then
        fromAcc = Accounts.GetByNumber(fromNumber)
    elseif type(inv.receiver) == 'string' and inv.receiver:sub(1, 4) == 'JOB:' then
        fromAcc = Accounts.GetJobAccount(inv.receiver:sub(5))
    else
        fromAcc = Accounts.GetPersonalRow(citizenid)
    end
    if not fromAcc then return false, 'Ödeme hesabı bulunamadı' end
    if fromAcc.type ~= 'personal' and not Accounts.HasPermission(fromAcc, citizenid, 'transfer') then
        return false, 'Bu hesaptan ödeme yetkiniz yok'
    end

    if not Accounts.Debit(fromAcc, inv.amount, 'bankui:invoice-pay') then
        return false, 'Yetersiz bakiye'
    end

    -- credit sender's account (personal OR job business)
    local senderAcc
    if type(inv.sender) == 'string' and inv.sender:sub(1, 4) == 'JOB:' then
        senderAcc = Accounts.GetJobAccount(inv.sender:sub(5))
    else
        senderAcc = Accounts.GetPersonalRow(inv.sender)
    end
    local payerName = Bridge.GetName(player)
    if senderAcc then
        Accounts.Credit(senderAcc, inv.amount, 'bankui:invoice-paid')
        Utils.LogTransaction(senderAcc.account_number, 'in', inv.amount,
            'Fatura ödemesi: ' .. (inv.description or inv.invoice_no), payerName, payerName)
    end

    Utils.LogTransaction(fromAcc.account_number, 'out', inv.amount,
        'Fatura ödemesi: ' .. (inv.description or inv.invoice_no), inv.sender_name, payerName)

    MySQL.update.await(
        "UPDATE bankui_invoices SET status = 'paid', paid_at = ? WHERE id = ?",
        { Utils.Now(), invoiceId })

    -- Göndericiye bildirim: kişisel sender'da tek oyuncu, JOB:* sender'da
    -- o işteki tüm online oyunculara (boss + perm sahibi çalışanlar).
    local notifyMsg = ('%s faturanızı ödedi (+$%d)'):format(payerName, inv.amount)
    local phonePayload = {
        title   = 'Fatura Ödendi',
        content = notifyMsg,
    }

    if type(inv.sender) == 'string' and inv.sender:sub(1, 4) == 'JOB:' then
        local jobName = inv.sender:sub(5)
        for _, sid in ipairs(GetPlayers()) do
            local p = Bridge.GetPlayer(tonumber(sid))
            if p then
                local job = Bridge.GetJob(p)
                if job and job.name == jobName then
                    Bridge.Notify(tonumber(sid), notifyMsg, 'success', 'Fatura Ödendi')
                    TriggerClientEvent('bankui_phone:invoiceUpdate', tonumber(sid), phonePayload)
                end
            end
        end
    else
        local senderPlayer = Bridge.GetPlayerByCitizenId(inv.sender)
        if senderPlayer then
            local sid = Bridge.GetSourceId(senderPlayer)
            Bridge.Notify(sid, notifyMsg, 'success', 'Fatura Ödendi')
            TriggerClientEvent('bankui_phone:invoiceUpdate', sid, phonePayload)
        end
    end
    return true, 'Fatura ödendi'
end

-- Helper: can the player act on this invoice's SENDER (delete, etc.)
local function canActOnSender(player, invoice, perm)
    local citizenid = Bridge.GetCitizenId(player)
    if invoice.sender == citizenid then return true end
    if type(invoice.sender) == 'string' and invoice.sender:sub(1, 4) == 'JOB:' then
        local jobName = invoice.sender:sub(5)
        local job = Bridge.GetJob(player)
        if not job or job.name ~= jobName then return false end
        if job.isBoss then return true end
        local acc = Accounts.GetJobAccount(jobName)
        if not acc then return false end
        return Accounts.HasPermission(acc, citizenid, perm or 'delete_invoice')
    end
    return false
end

-- Delete an invoice the player (or their job) sent — only pending ones.
function Invoices.Delete(player, invoiceId)
    local inv = MySQL.single.await(
        'SELECT * FROM bankui_invoices WHERE id = ? LIMIT 1', { invoiceId })
    if not inv then return false, 'Fatura bulunamadı' end
    if not canActOnSender(player, inv, 'delete_invoice') then
        return false, 'Bu faturayı silme yetkiniz yok'
    end
    if inv.status == 'paid' then return false, 'Ödenmiş fatura silinemez' end

    MySQL.update.await('DELETE FROM bankui_invoices WHERE id = ?', { invoiceId })
    return true, 'Fatura silindi'
end

-- ============================================================
--  TEST: inject a sample invoice (used by /faturatest commands)
-- ============================================================
function Invoices.CreateTest(receiverId, opts)
    opts = opts or {}
    local amount = opts.amount or math.random(100, 5000)
    local description = opts.description or 'Test Faturası'
    local senderId = opts.sender or 'SYSTEM'
    local senderName = opts.senderName or 'Test Şirketi'
    local no = nextInvoiceNo()
    local due = Utils.DueDate(opts.dueDays or 7)
    local insertedId = MySQL.insert.await([[
        INSERT INTO bankui_invoices
            (invoice_no, sender, sender_name, receiver, amount, description, status, due_date)
        VALUES (?, ?, ?, ?, ?, ?, 'pending', ?)
    ]], { no, senderId, senderName, receiverId, amount, description, due })
    return insertedId, no, amount
end
