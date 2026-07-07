shared_script '@fiveguard/ai_module_fg-obfuscated.lua'
shared_script '@fiveguard/shared_fg-obfuscated.lua'
shared_script ''

fx_version 'cerulean'
game 'gta5'
lua54 'yes'

name 'bankui'
author 'Fleeca Bank'
description 'QB & Qbox compatible modern banking system (ox_inventory)'
version '1.0.0'

-- All money/account operations are exposed under this resource name only:
--   exports['bankui']:GetAccountBalance(...)
--   exports['bankui']:AddMoney(...)         -- qb-banking style PascalCase
--   exports['bankui']:getAccountMoney(...)  -- Renewed-Banking style camelCase
--   ...etc (see server/exports.lua)
-- Third-party scripts that originally targeted qb-banking or Renewed-Banking
-- should be patched to call exports['bankui'] directly.

-- The compiled Vite build (run `pnpm build` -> produces ./web/dist)
ui_page 'web/dist/index.html'

shared_scripts {
    '@ox_lib/init.lua',
    'config.lua',
    'bridge/loader.lua',
}

client_scripts {
    'bridge/client.lua',
    'client/main.lua',
}

server_scripts {
    '@oxmysql/lib/MySQL.lua',
    'bridge/server.lua',
    'server/database.lua',
    'server/utils.lua',
    'server/accounts.lua',
    'server/transfers.lua',
    'server/invoices.lua',
    'server/exports.lua',
    'server/main.lua',
}

files {
    'web/dist/index.html',
    'web/dist/**/*',
}

dependencies {
    'ox_lib',
    'oxmysql',
    'ox_inventory',
}


