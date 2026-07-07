-- ============================================================
--  server/utils.lua
--  Shared helpers: account-number generation, transaction logging,
--  date helpers, money sanitising.
-- ============================================================

Utils = {}

local CHARS = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789' -- no confusing 0/O/1/I

-- Generate a unique account number (American style: letters + numbers).
function Utils.GenerateAccountNumber()
    local len = Config.AccountNumberLength or 8
    for _ = 1, 25 do
        local out = {}
        for i = 1, len do
            local idx = math.random(1, #CHARS)
            out[i] = CHARS:sub(idx, idx)
        end
        local num = table.concat(out)
        local exists = MySQL.scalar.await(
            'SELECT 1 FROM bankui_accounts WHERE account_number = ?', { num })
        if not exists then return num end
    end
    -- Extremely unlikely fallback
    return ('%s%d'):format(CHARS:sub(1, 4), math.random(1000, 9999))
end

-- Validate & coerce a money amount to a positive integer.
function Utils.SanitizeAmount(amount)
    local n = math.floor(tonumber(amount) or 0)
    if n <= 0 then return nil end
    return n
end

-- Insert a transaction row.
-- ttype: 'deposit' | 'withdraw' | 'in' | 'out'
-- counterparty: the OTHER party (recipient on 'out', sender on 'in', the
--   acting player's name on 'deposit'/'withdraw' since there's no third party).
-- actorName: the player who PERFORMED the action (matters for shared/business
--   accounts so the history shows "deposited by X" vs the account owner).
function Utils.LogTransaction(accountNumber, ttype, amount, description, counterparty, actorName)
    MySQL.insert('INSERT INTO bankui_transactions (account_number, type, amount, description, counterparty, actor_name) VALUES (?, ?, ?, ?, ?, ?)',
        { accountNumber, ttype, amount, description, counterparty, actorName })
end

-- yyyy-mm-dd of now + days
function Utils.DueDate(days)
    return os.date('%Y-%m-%d', os.time() + (days * 86400))
end

-- Human-readable timestamp helper used by the UI is generated client-side;
-- the server returns ISO strings and lets the UI format them.
function Utils.Now()
    return os.date('%Y-%m-%d %H:%M:%S')
end
