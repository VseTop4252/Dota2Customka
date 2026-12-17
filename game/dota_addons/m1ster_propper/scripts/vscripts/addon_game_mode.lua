require("m1ster_propper")

if M1sterPropperGameMode == nil then M1sterPropperGameMode = class({}) end

function Precache(context)
    PrecacheResource("particle", "particles/items_fx/enchanted_mango.vpcf", context)
    PrecacheResource("particle", "particles/units/heroes/hero_alchemist/alchemist_acid_spray.vpcf", context)
    PrecacheResource("particle", "particles/units/heroes/hero_bloodseeker/bloodseeker_bloodrite.vpcf", context)
    PrecacheResource("particle", "particles/ui_mouseactions/drag_selected_ring.vpcf", context)
    PrecacheResource("particle", "particles/units/heroes/hero_enigma/enigma_malefice.vpcf", context)
    PrecacheResource("particle", "particles/units/heroes/hero_bristleback/bristleback_viscous_nasal_goo.vpcf", context)
end

function Activate()
    GameRules.M1sterPropperGameMode = M1sterPropperGameMode()
    GameRules.M1sterPropperGameMode:InitGameMode()
end

function M1sterPropperGameMode:InitGameMode()
    GameRules:SetCustomGameTeamMaxPlayers(DOTA_TEAM_GOODGUYS, 1)
    GameRules:SetCustomGameTeamMaxPlayers(DOTA_TEAM_BADGUYS, 5)
    GameRules:SetHeroSelectionTime(60)
    GameRules:SetPreGameTime(60)
    GameRules:SetStrategyTime(0)
    GameRules:SetShowcaseTime(0)
    GameRules:SetUseUniversalShopMode(false)
    GameRules:SetSameHeroSelectionEnabled(true)

    ListenToGameEvent("player_connect_full", Dynamic_Wrap(M1sterPropperGameMode, "OnPlayerConnectFull"), self)
    ListenToGameEvent("npc_spawned", Dynamic_Wrap(M1sterPropperGameMode, "OnNPCSpawned"), self)
    ListenToGameEvent("game_rules_state_change", Dynamic_Wrap(M1sterPropperGameMode, "OnStateChange"), self)
end

function M1sterPropperGameMode:OnPlayerConnectFull(event)
    local pid = event.PlayerID
    if pid == nil or pid < 0 then return end

    local ids = {}
    for i = 0, DOTA_MAX_TEAM_PLAYERS - 1 do
        if PlayerResource:IsValidPlayerID(i) and PlayerResource:GetPlayer(i) then table.insert(ids, i) end
    end
    table.sort(ids)
    for index, playerID in ipairs(ids) do
        local team = (index == 1) and DOTA_TEAM_GOODGUYS or DOTA_TEAM_BADGUYS
        PlayerResource:SetCustomTeamAssignment(playerID, team)
        PlayerResource:SetTeam(playerID, team)
    end
end

function M1sterPropperGameMode:OnNPCSpawned(event)
    local unit = EntIndexToHScript(event.entindex)
    if not unit or unit:IsNull() or not unit:IsRealHero() then return end
    if unit:GetTeamNumber() == DOTA_TEAM_GOODGUYS and unit:GetUnitName() == "npc_dota_hero_crystal_maiden" then
        local spit = unit:FindAbilityByName("mp_spit")
        if spit and spit:GetLevel() < 1 then spit:SetLevel(1) end
        if not unit:HasModifier("modifier_mp_status_resistance") then
            unit:AddNewModifier(unit, nil, "modifier_mp_status_resistance", {})
        end
    end
end

function M1sterPropperGameMode:OnStateChange()
    if GameRules:State_Get() == DOTA_GAMERULES_STATE_GAME_IN_PROGRESS then
        print("[M1ster_Propper] 1v5 match started")
    end
end