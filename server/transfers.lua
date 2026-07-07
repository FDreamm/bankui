-- ============================================================
--  server/transfers.lua
--  Deposit / withdraw (cash <-> account) and account-to-account
--  transfers. All money movement is funnelled through here so the
--  transaction log stays consistent.
-- ============================================================

Transfers = {}

-- Deposit physical cash into an account the player may use.
-- Returns true | false, message
function Transfers.Deposit(player, accountNumber, amount)
    amount = Utils.SanitizeAmount(amount)
    if not amount then return false, 'Geçersiz tutar' end

    local citizenid = Bridge.GetCitizenId(player)
    local acc = Accounts.GetByNumber(accountNumber)
    if not acc then return false, 'Hesap bulunamadı' end

    -- access check: own personal account OR member/owner of a shared one
    if acc.type == 'personal' then
        if acc.owner ~= citizenid then return false, 'Bu hesaba erişiminiz yok' end
    else
        if not Accounts.HasPermission(acc, citizenid, 'transfer') then
            return false, 'Bu hesaba para yatırma yetkiniz yok'
        end
    end

    if Bridge.GetMoney(player, 'cash') < amount then
        return false, 'Yeterli nakit yok'
    end

    if not Bridge.RemoveMoney(player, 'cash', amount, 'bankui:deposit') then
        return false, 'Nakit alınamadı'
    end
    local actor = Bridge.GetName(player)
    Accounts.Credit(acc, amount, 'bankui:deposit')
    -- counterparty = actor (no third party on cash deposit) so the UI can show
    -- "deposited by X" even when reading a counterparty-shaped column.
    Utils.LogTransaction(accountNumber, 'deposit', amount, 'Para yatırma', actor, actor)
    return true, ('$%d yatırıldı'):format(amount)
end

-- Withdraw money from an account into physical cash.
function Transfers.Withdraw(player, accountNumber, amount)
    amount = Utils.SanitizeAmount(amount)
    if not amount then return false, 'Geçersiz tutar' end

    local citizenid = Bridge.GetCitizenId(player)
    local acc = Accounts.GetByNumber(accountNumber)
    if not acc then return false, 'Hesap bulunamadı' end

    if acc.type == 'personal' then
        if acc.owner ~= citizenid then return false, 'Bu hesaba erişiminiz yok' end
    else
        if not Accounts.HasPermission(acc, citizenid, 'transfer') then
            return false, 'Bu hesaptan para çekme yetkiniz yok'
        end
    end

    if not Accounts.Debit(acc, amount, 'bankui:withdraw') then
        return false, 'Yetersiz bakiye'
    end
    Bridge.AddMoney(player, 'cash', amount, 'bankui:withdraw')
    local actor = Bridge.GetName(player)
    Utils.LogTransaction(accountNumber, 'withdraw', amount, 'Para çekme', actor, actor)
    return true, ('$%d çekildi'):format(amount)
end

-- Transfer money from one of the player's accounts to ANY account number.
-- fromNumber may be nil -> defaults to the player's personal account.
function Transfers.Transfer(player, fromNumber, toNumber, amount, description)
    amount = Utils.SanitizeAmount(amount)
    if not amount then return false, 'Geçersiz tutar' end

    local citizenid = Bridge.GetCitizenId(player)

    -- resolve source account (default: personal)
    local fromAcc
    if fromNumber and fromNumber ~= '' then
        fromAcc = Accounts.GetByNumber(fromNumber)
    else
        fromAcc = Accounts.GetPersonalRow(citizenid)
    end
    if not fromAcc then return false, 'Gönderen hesap bulunamadı' end

    -- access on source
    if fromAcc.type == 'personal' then
        if fromAcc.owner ~= citizenid then return false, 'Bu hesaptan transfer yetkiniz yok' end
    else
        if not Accounts.HasPermission(fromAcc, citizenid, 'transfer') then
            return false, 'Bu hesaptan transfer yetkiniz yok'
        end
    end

    local toAcc = Accounts.GetByNumber(toNumber)
    if not toAcc then return false, 'Alıcı hesap bulunamadı' end
    if toAcc.account_number == fromAcc.account_number then
        return false, 'Aynı hesaba transfer yapılamaz'
    end

    -- move money: debit first (atomic), then credit.
    -- Credit can only fail if the target row is invalid (shouldn't happen — we
    -- just resolved it via GetByNumber) but we guard anyway: roll the debit
    -- back to the source so no money is destroyed.
    if not Accounts.Debit(fromAcc, amount, 'bankui:transfer-out') then
        return false, 'Yetersiz bakiye'
    end
    if not Accounts.Credit(toAcc, amount, 'bankui:transfer-in') then
        Accounts.Credit(fromAcc, amount, 'bankui:transfer-rollback')
        return false, 'Transfer başarısız (alıcı hesap yazılamadı)'
    end

    local senderName = Bridge.GetName(player)
    local recvChar = Bridge.FindCharacter(toAcc.owner)
    local recvName = recvChar and recvChar.name or toAcc.name

    -- Always record the actor (the player who triggered the transfer). This is
    -- what makes shared/business history readable — without it you can't tell
    -- which member moved money out of a shared account.
    Utils.LogTransaction(fromAcc.account_number, 'out', amount, description or 'Transfer', recvName, senderName)
    Utils.LogTransaction(toAcc.account_number, 'in', amount, description or 'Transfer', senderName, senderName)

    -- notify recipient if online
    local recvPlayer = Bridge.GetPlayerByCitizenId(toAcc.owner)
    if recvPlayer then
        Bridge.Notify(Bridge.GetSourceId(recvPlayer),
            ('%s kişisinden $%d aldınız'):format(senderName, amount), 'success', 'Gelen Transfer')
    end

    return true, ('$%d gönderildi'):format(amount)
end
