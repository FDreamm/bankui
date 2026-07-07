-- ============================================================
--  client/main.lua
--  NUI controller: opens/closes the bank UI, spawns bank peds +
--  blips and ATM target options, and proxies every NUI action to
--  the server through ox_lib callbacks.
--
--  Open modes
--  ----------
--  'full' (peds + /faturakes) → all tabs (personal, business, invoices)
--  'atm'  (ox_target on ATM)  → limited shell: personal only with
--                               deposit / withdraw / transfer.
-- ============================================================

local uiOpen = false
local spawnedPeds = {}

-- --------------------------------------------------------------------------
--  OPEN / CLOSE
-- --------------------------------------------------------------------------

local function closeUI()
    if not uiOpen then return end
    uiOpen = false
    SetNuiFocus(false, false)
    SendNUIMessage({ action = 'setVisible', data = false })
end

local function openUI(opts)
    opts = opts or {}
    if uiOpen then return end
    if not Bridge.IsLoggedIn() then return end

    local data = lib.callback.await('bankui:getData', false)
    if not data then
        Bridge.Notify({ title = 'Banka', description = 'Veriler alınamadı', type = 'error' })
        return
    end

    -- Mode + one-shot intent live next to the bootstrap payload; the React
    -- context picks them up via `useNuiEvent("bootstrap")` and resets them
    -- when the panel closes so the next open starts clean.
    data.mode = opts.mode or 'full'
    data.intent = opts.intent or nil

    uiOpen = true
    SetNuiFocus(true, true)
    SendNUIMessage({ action = 'setVisible', data = true })
    SendNUIMessage({ action = 'bootstrap', data = data })
end

-- Refresh the dataset in the open UI (after an action).
local function refresh()
    if not uiOpen then return end
    local data = lib.callback.await('bankui:getData', false)
    if data then SendNUIMessage({ action = 'bootstrap', data = data }) end
end

-- --------------------------------------------------------------------------
--  Resource lifecycle
-- --------------------------------------------------------------------------

-- Close with ESC handled NUI-side; also force-close on resource stop.
AddEventHandler('onResourceStop', function(res)
    if res == GetCurrentResourceName() and uiOpen then
        SetNuiFocus(false, false)
    end
end)

-- --------------------------------------------------------------------------
--  NUI CALLBACKS
-- --------------------------------------------------------------------------

RegisterNUICallback('close', function(_, cb)
    closeUI()
    cb({ ok = true })
end)

-- Account lookup for the live search boxes.
RegisterNUICallback('lookup', function(data, cb)
    local result = lib.callback.await('bankui:lookup', false, data.query)
    cb(result or {})
end)

-- Map of NUI action -> server callback name.
local SERVER_ACTIONS = {
    transfer            = 'bankui:transfer',
    deposit             = 'bankui:deposit',
    withdraw            = 'bankui:withdraw',
    createSharedAccount = 'bankui:createSharedAccount',
    addMember           = 'bankui:addMember',
    removeMember        = 'bankui:removeMember',
    updatePermissions   = 'bankui:updatePermissions',
    transferOwnership   = 'bankui:transferOwnership',
    sendInvoice         = 'bankui:sendInvoice',
    payInvoice          = 'bankui:payInvoice',
    deleteInvoice       = 'bankui:deleteInvoice',
}

-- Register one NUI callback per action that forwards to its server callback,
-- then refreshes the dataset so the UI reflects the new state.
for nuiName, serverName in pairs(SERVER_ACTIONS) do
    RegisterNUICallback(nuiName, function(data, cb)
        local result = lib.callback.await(serverName, false, data or {})
        cb(result or { ok = false })
        if result and result.ok then refresh() end
    end)
end

-- Manual refresh request from the UI.
RegisterNUICallback('refresh', function(_, cb)
    refresh()
    cb({ ok = true })
end)

-- --------------------------------------------------------------------------
--  BANK PEDS + BLIPS + ox_target (peds + ATM models)
-- --------------------------------------------------------------------------

local function spawnBanks()
    if not Config.UsePeds then return end

    for _, loc in ipairs(Config.Locations) do
        -- blip
        if Config.Blip.enabled then
            local blip = AddBlipForCoord(loc.x, loc.y, loc.z)
            SetBlipSprite(blip, Config.Blip.sprite)
            SetBlipColour(blip, Config.Blip.color)
            SetBlipScale(blip, Config.Blip.scale + 0.0)
            SetBlipAsShortRange(blip, true)
            BeginTextCommandSetBlipName('STRING')
            AddTextComponentSubstringPlayerName(Config.Blip.label)
            EndTextCommandSetBlipName(blip)
        end

        -- ped
        CreateThread(function()
            local model = type(Config.PedModel) == 'string' and joaat(Config.PedModel) or Config.PedModel
            RequestModel(model)
            local t = 0
            while not HasModelLoaded(model) and t < 200 do Wait(10) t = t + 1 end
            
            if not HasModelLoaded(model) then
                return
            end

            local ped = CreatePed(4, model, loc.x, loc.y, loc.z - 1.0, loc.w, false, true)

            if ped == 0 or not DoesEntityExist(ped) then
                return
            end

            SetEntityInvincible(ped, true)
            SetBlockingOfNonTemporaryEvents(ped, true)
            FreezeEntityPosition(ped, true)
            SetModelAsNoLongerNeeded(model)
            spawnedPeds[#spawnedPeds + 1] = ped

            if GetResourceState('ox_target') == 'started' then
                local retries = 0
                while not DoesEntityExist(ped) and retries < 10 do
                    Wait(10)
                    retries = retries + 1
                end
                exports.ox_target:addLocalEntity(ped, {
                    {
                        name = 'bankui_open',
                        icon = 'fa-solid fa-building-columns',
                        label = 'Bankaya Eriş',
                        onSelect = function() openUI({ mode = 'full' }) end,
                        distance = 3.5,
                    },
                })
            end
        end)
    end
end

-- Attach an interaction to every ATM prop on the map so the player can open
-- the bank in 'atm' mode without travelling to a bank branch.
local function spawnAtmTargets()
    if not Config.AtmModels or #Config.AtmModels == 0 then return end
    if GetResourceState('ox_target') ~= 'started' then return end

    exports.ox_target:addModel(Config.AtmModels, {
        {
            name     = 'bankui_atm',
            icon     = Config.AtmInteraction.icon,
            label    = Config.AtmInteraction.label,
            distance = Config.AtmInteraction.distance,
            onSelect = function() openUI({ mode = 'atm' }) end,
        },
    })
end

CreateThread(function()
    while not Bridge.IsLoggedIn() do Wait(500) end
    spawnBanks()
    spawnAtmTargets()
end)

AddEventHandler('onResourceStop', function(res)
    if res ~= GetCurrentResourceName() then return end
    for _, ped in ipairs(spawnedPeds) do
        if DoesEntityExist(ped) then DeleteEntity(ped) end
    end
    if Config.AtmModels and #Config.AtmModels > 0
        and GetResourceState('ox_target') == 'started' then
        exports.ox_target:removeModel(Config.AtmModels, 'bankui_atm')
    end
end)

-- Server may ask the client to refresh (e.g. incoming transfer).
RegisterNetEvent('bankui:client:refresh', function()
    refresh()
end)

-- Server-triggered open with a one-shot intent. Used by /faturakes to drop
-- the player straight into the corporate-invoice modal.
RegisterNetEvent('bankui:client:openWithIntent', function(opts)
    openUI(opts or {})
end)
