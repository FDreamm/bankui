-- ============================================================
--  bankui database schema
--  Tables are also auto-created on resource start (server/database.lua),
--  this file is provided for manual import / reference.
-- ============================================================

CREATE TABLE IF NOT EXISTS `bankui_accounts` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `account_number` VARCHAR(16) NOT NULL,
  `owner` VARCHAR(64) NOT NULL,
  `name` VARCHAR(64) NOT NULL,
  `type` ENUM('personal','shared','business') NOT NULL DEFAULT 'shared',
  `balance` BIGINT NOT NULL DEFAULT 0,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  UNIQUE KEY `uniq_account_number` (`account_number`),
  KEY `idx_owner` (`owner`)
);

CREATE TABLE IF NOT EXISTS `bankui_members` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `account_number` VARCHAR(16) NOT NULL,
  `citizenid` VARCHAR(64) NOT NULL,
  `name` VARCHAR(64) NOT NULL,
  `role` VARCHAR(32) NOT NULL DEFAULT 'Çalışan',
  `permissions` LONGTEXT NOT NULL,
  UNIQUE KEY `uniq_member` (`account_number`, `citizenid`),
  KEY `idx_account` (`account_number`)
);

CREATE TABLE IF NOT EXISTS `bankui_transactions` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `account_number` VARCHAR(16) NOT NULL,
  `type` VARCHAR(16) NOT NULL,
  `amount` BIGINT NOT NULL,
  `description` VARCHAR(128) DEFAULT NULL,
  `counterparty` VARCHAR(64) DEFAULT NULL,
  `actor_name` VARCHAR(64) DEFAULT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_acc` (`account_number`)
);

CREATE TABLE IF NOT EXISTS `bankui_invoices` (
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
);

CREATE TABLE IF NOT EXISTS `bankui_credit` (
  `citizenid` VARCHAR(64) NOT NULL PRIMARY KEY,
  `score` INT NOT NULL DEFAULT 700,
  `updated_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS `bankui_loans` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `citizenid` VARCHAR(64) NOT NULL,
  `type` VARCHAR(48) NOT NULL,
  `original_amount` BIGINT NOT NULL,
  `remaining` BIGINT NOT NULL,
  `apr` DECIMAL(5,2) NOT NULL,
  `monthly_payment` BIGINT NOT NULL,
  `term` INT NOT NULL,
  `status` VARCHAR(16) NOT NULL DEFAULT 'current',
  `next_due` DATE DEFAULT NULL,
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_citizen` (`citizenid`)
);

CREATE TABLE IF NOT EXISTS `bankui_loan_applications` (
  `id` INT AUTO_INCREMENT PRIMARY KEY,
  `citizenid` VARCHAR(64) NOT NULL,
  `type` VARCHAR(48) NOT NULL,
  `amount` BIGINT NOT NULL,
  `term` INT NOT NULL,
  `purpose` VARCHAR(128) DEFAULT NULL,
  `status` VARCHAR(16) NOT NULL DEFAULT 'pending',
  `created_at` TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
  KEY `idx_citizen` (`citizenid`)
);
