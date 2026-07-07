Config = {}

-- ============================================================
--  GENERAL
-- ============================================================

-- 'auto' tries to detect qbx_core first, then qb-core.
-- You can hard-set 'qbx' or 'qb' to skip detection.
Config.Framework = 'auto'

-- ox_inventory money item used for physical cash.
-- Both qb-core and qbx_core sync 'cash' money with this item.
Config.CashItem = 'money'

-- Notifications are sent through ox_lib (lib.notify) on the client.
Config.Locale = 'tr'

-- ============================================================
--  ACCESS — how the player opens the bank UI
--
--  No slash command and no keybind: the bank UI is opened only by
--  interacting with a bank ped (full UI) or an ATM prop (ATM mode,
--  personal account only). /faturakes is the lone command and only
--  opens the UI for the corporate-invoice flow when the caller has
--  the matching job permission.
-- ============================================================

-- Open near physical bank locations (ped + blip + ox_target).
Config.UsePeds = true
Config.PedModel = `ig_bankman`

-- ATM props the player can interact with via ox_target. Opens the bank UI
-- in 'atm' mode (limited surface: personal account + deposit/withdraw/
-- transfer). The three GTA V vanilla ATMs cover every map ATM.
Config.AtmModels = {
    'prop_atm_01',
    'prop_atm_02',
    'prop_atm_03',
    'prop_fleeca_atm',
}

Config.AtmInteraction = {
    label    = 'ATM Kullan',
    icon     = 'fa-solid fa-credit-card',
    distance = 3.0,
}

-- Blip styling for bank locations
Config.Blip = {
    enabled = true,
    sprite  = 108,
    color   = 2,
    scale   = 0.8,
    label   = 'Banka',
}

-- Bank location coordinates (Fleeca branches). vec4(x, y, z, heading)
Config.Locations = {
    vec4(149.58, -1042.05, 29.30, 341.82),
    vec4(-1211.91, -331.86, 37.78, 28.02),
    vec4(-2961.22, 482.98, 15.70, 88.78),
    vec4(-111.18, 6469.95, 31.63, 131.13),
    vec4(313.95, -280.44, 54.25, 338.05),
    vec4(-351.27, -51.24, 49.13, 339.71),
    vec4(1174.90, 2708.16, 38.09, 180.36),
    vec4(253.70, 224.34, 106.28, 110.49),
}

-- ============================================================
--  BANKING RULES
-- ============================================================

-- Format of generated account numbers (American style: letters + numbers).
Config.AccountNumberLength = 8

-- Default starting name for a player's personal account.
Config.PersonalAccountName = 'Vadesiz Hesap'

-- Fee (flat) applied when creating a shared/business account. 0 = free.
Config.SharedAccountCreationFee = 0

-- Max number of shared/business accounts a single citizen may own.
Config.MaxSharedAccounts = 3

-- ============================================================
--  PERMISSIONS — available permission ids for shared accounts
--  (must match the ids used by the UI)
-- ============================================================
Config.Permissions = {
    'view',           -- Sadece Görüntüleme
    'transfer',       -- Transfer
    'invoice',        -- Faturalama
    'delete_invoice', -- Fatura Silme
    'members',        -- Üye Yönetimi
    'all',            -- Tam Yetki
}

-- Roles selectable when adding a member (label only).
Config.Roles = { 'Çalışan', 'Muhasebeci', 'Yönetici' }
Config.OwnerRole = 'Sahip'

-- ============================================================
--  INVOICES
-- ============================================================
Config.Invoice = {
    prefix = 'FTR',          -- invoice number prefix -> FTR-2024-001
    defaultDueDays = 14,     -- due date = now + N days
    maxAmount = 1000000,     -- safety cap
}

