-- ============================================================
--  server/database.lua
--  Auto-creates all bankui tables on resource start.
-- ============================================================

local schema = {
[[CREATE TABLE IF NOT EXISTS `bankui_accounts` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `account_number` VARCHAR(16) NOT NULL,
  `owner` VARCHAR(64) NOT NULL,
  `name` VARCHAR(64) NOT NULL,
  `type` ENUM('personal','shared','business') NOT NULL DEFAULT 'shared',
  `balance` BIGINT NOT NULL DEFAULT 0,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY `uniq_account_number` (`account_number`),
  KEY `idx_owner` (`owner`)
)]],
[[CREATE TABLE IF NOT EXISTS `bankui_members` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `account_number` VARCHAR(16) NOT NULL,
  `citizenid` VARCHAR(64) NOT NULL,
  `name` VARCHAR(64) NOT NULL,
  `role` VARCHAR(32) NOT NULL DEFAULT 'Çalışan',
  `permissions` LONGTEXT NOT NULL,
  UNIQUE KEY `uniq_member` (`account_number`, `citizenid`),
  KEY `idx_account` (`account_number`)
)]],
[[CREATE TABLE IF NOT EXISTS `bankui_transactions` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `account_number` VARCHAR(16) NOT NULL,
  `type` VARCHAR(16) NOT NULL,
  `amount` BIGINT NOT NULL,
  `description` VARCHAR(128) DEFAULT NULL,
  `counterparty` VARCHAR(64) DEFAULT NULL,
  `actor_name` VARCHAR(64) DEFAULT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_acc` (`account_number`)
)]],
[[CREATE TABLE IF NOT EXISTS `bankui_invoices` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `invoice_no` VARCHAR(24) NOT NULL,
  `sender` VARCHAR(64) NOT NULL,
  `sender_name` VARCHAR(64) DEFAULT NULL,
  `receiver` VARCHAR(64) NOT NULL,
  `amount` BIGINT NOT NULL,
  `description` VARCHAR(128) DEFAULT NULL,
  `status` ENUM('pending','paid','overdue') NOT NULL DEFAULT 'pending',
  `due_date` DATE DEFAULT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  `paid_at` TIMESTAMP NULL DEFAULT NULL,
  UNIQUE KEY `uniq_invoice_no` (`invoice_no`),
  KEY `idx_receiver` (`receiver`),
  KEY `idx_sender` (`sender`)
)]],
-- NOTE: bankui_credit / bankui_loans / bankui_loan_applications used to be
-- created here for a planned credit/loan feature that never shipped. Removed
-- from the auto-create list so fresh installs don't carry dead tables.
-- Existing deployments are left untouched (no DROP) — drop them manually if
-- you want to reclaim the schema.
}

-- Idempotent ALTER migrations for already-installed deployments.
-- Adds columns we introduced after the original schema shipped.
local function ensureColumn(table_, column, definition)
    local exists = MySQL.scalar.await([[
        SELECT 1 FROM INFORMATION_SCHEMA.COLUMNS
        WHERE TABLE_SCHEMA = DATABASE()
          AND TABLE_NAME = ?
          AND COLUMN_NAME = ?
        LIMIT 1
    ]], { table_, column })
    if not exists then
        MySQL.query.await(('ALTER TABLE `%s` ADD COLUMN `%s` %s'):format(table_, column, definition))
    end
end

CreateThread(function()
    -- Wait for oxmysql to be ready
    while GetResourceState('oxmysql') ~= 'started' do Wait(100) end
    for _, query in ipairs(schema) do
        MySQL.query.await(query)
    end
    -- Migrations for existing installs
    ensureColumn('bankui_transactions', 'actor_name', 'VARCHAR(64) DEFAULT NULL')
    print('^2[bankui] Database tables ready^0')
end)
