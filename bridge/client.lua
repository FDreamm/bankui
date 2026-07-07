-- ============================================================
--  bridge/client.lua
--  Unified client-side framework helpers. Notifications use ox_lib
--  so they look identical on qb-core and qbx_core.
-- ============================================================

Bridge = {}

function Bridge.Notify(data)
    lib.notify({
        title = data.title,
        description = data.description,
        type = data.type or 'inform',
        position = 'top-right',
    })
end

-- Server-pushed notifications
RegisterNetEvent('bankui:client:notify', function(data)
    Bridge.Notify(data)
end)

-- Returns true once the player is fully loaded into a character.
function Bridge.IsLoggedIn()
    return LocalPlayer.state.isLoggedIn == true
end
