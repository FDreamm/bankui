-- ============================================================
--  bridge/loader.lua  (shared)
--  Detects the active framework once and exposes it globally as
--  `Framework` ('qbx' | 'qb'). Both client.lua and server.lua read it.
-- ============================================================

local function resourceStarted(name)
    return GetResourceState(name) == 'started' or GetResourceState(name) == 'starting'
end

local function detect()
    if Config and Config.Framework and Config.Framework ~= 'auto' then
        return Config.Framework
    end
    if resourceStarted('qbx_core') then return 'qbx' end
    if resourceStarted('qb-core') then return 'qb' end
    -- Fallback: assume qbx (this is a Qbox base server)
    return 'qbx'
end

Framework = detect()

if not Framework then
    print('^1[bankui] No supported framework found (qbx_core / qb-core)^0')
else
    print(('^2[bankui] Framework detected: %s^0'):format(Framework))
end
