-- M1ster_Propper custom hero. Mechanics are implemented in Lua for Dota 2 Workshop Tools.

LinkLuaModifier("modifier_mp_stack_counter", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_innate_aura", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_innate_aura_target", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_status_resistance", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_kiwi_trap", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_kiwi_root", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_ragebait", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_ragebait_reduction", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_gravity_pull", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)

mp_wet_dash = class({})
mp_gravity_potion = class({})
mp_fruit_attack = class({})
mp_spit = class({})
mp_ragebait = class({})
mp_slippery_type = class({})

-- =====================================================================
-- VISUAL SETTINGS
-- =====================================================================
local MP_ZONE_PARTICLE         = "particles/units/heroes/hero_alchemist/alchemist_acid_spray.vpcf"
local MP_FRUIT_PARTICLE        = "particles/items_fx/enchanted_mango.vpcf"
local MP_GRAVITY_RING_PARTICLE = "particles/ui_mouseactions/drag_selected_ring.vpcf"
local MP_GRAVITY_FILL_PARTICLE = "particles/units/heroes/hero_bloodseeker/bloodseeker_bloodrite.vpcf"
local MP_GRAVITY_RING_COLOR    = Vector(255, 40, 40)
local MP_KIWI_SHOW_ZONE        = true

-- 1 = красное кольцо | 2 = красная лужа | 3 = оба | 4 = зелёная лужа (запасной)
-- меняется на лету командой в чат: -wzone 1 / 2 / 3 / 4
local MP_GRAVITY_ZONE_STYLE = 1

-- =====================================================================
-- HELPERS
-- =====================================================================

local function IsEnemyHero(caster, unit)
    return unit and not unit:IsNull() and unit:IsHero() and unit:GetTeamNumber() ~= caster:GetTeamNumber()
end

local function FindEnemyHeroes(caster, point, radius, includeMagicImmune)
    local flags = DOTA_UNIT_TARGET_FLAG_NONE
    if includeMagicImmune then flags = flags + DOTA_UNIT_TARGET_FLAG_MAGIC_IMMUNE_ENEMIES end
    return FindUnitsInRadius(caster:GetTeamNumber(), point, nil, radius,
        DOTA_UNIT_TARGET_TEAM_ENEMY, DOTA_UNIT_TARGET_HERO, flags, FIND_ANY_ORDER, false)
end

local function DealDamageWithPopup(victim, attacker, damage, damage_type, ability)
    ApplyDamage({
        victim = victim,
        attacker = attacker,
        damage = damage,
        damage_type = damage_type,
        ability = ability
    })
    SendOverheadEventMessage(nil, OVERHEAD_ALERT_DAMAGE, victim, damage, nil)
end

local function GetInnateValue(caster, key, default)
    if not caster or caster:IsNull() then return default end
    local innate = caster:FindAbilityByName("mp_slippery_type")
    if not innate then return default end
    local value = innate:GetSpecialValueFor(key)
    if not value or value <= 0 then return default end
    return value
end

local function AddStacks(caster, target, amount, ability)
    if not IsEnemyHero(caster, target) or amount <= 0 then return end
    local expire = GetInnateValue(caster, "stack_expire", 10)
    local mod = target:FindModifierByName("modifier_mp_stack_counter")
    if not mod then
        mod = target:AddNewModifier(caster, ability, "modifier_mp_stack_counter", {duration = expire})
    else
        mod:SetDuration(expire, true)
    end
    if mod then
        local newCount = mod:GetStackCount() + amount
        mod:SetStackCount(newCount)
        SendOverheadEventMessage(nil, OVERHEAD_ALERT_BONUS_SPELL_DAMAGE, target, newCount, nil)
    end
end

-- статичный индикатор (киви): позиция задаётся через CP0
local function CreateRadiusIndicator(owner, pos, radius, fillParticle)
    local fx = {}
    if fillParticle then
        fx.fill = ParticleManager:CreateParticle(fillParticle, PATTACH_CUSTOMORIGIN, owner)
        ParticleManager:SetParticleControl(fx.fill, 0, pos)
        ParticleManager:SetParticleControl(fx.fill, 1, Vector(radius, 0, 0))
    end
    return fx
end

local function DestroyRadiusIndicator(fx)
    if not fx then return end
    for _, key in ipairs({"fill", "ring"}) do
        local p = fx[key]
        if p then
            ParticleManager:DestroyParticle(p, true)
            ParticleManager:ReleaseParticleIndex(p)
            fx[key] = nil
        end
    end
end

-- зона W: прикреплена к герою и едет за ним сама, CP0 не трогаем
local function CreateGravityZone(caster, radius)
    local fx = {}
    local style = MP_GRAVITY_ZONE_STYLE

    if style == 1 or style == 3 then
        fx.ring = ParticleManager:CreateParticle(MP_GRAVITY_RING_PARTICLE, PATTACH_ABSORIGIN_FOLLOW, caster)
        ParticleManager:SetParticleControl(fx.ring, 1, MP_GRAVITY_RING_COLOR)
        ParticleManager:SetParticleControl(fx.ring, 2, Vector(radius, 0, 0))
    end

    if style == 2 or style == 3 then
        fx.fill = ParticleManager:CreateParticle(MP_GRAVITY_FILL_PARTICLE, PATTACH_ABSORIGIN_FOLLOW, caster)
        ParticleManager:SetParticleControl(fx.fill, 1, Vector(radius, 0, 0))
    end

    if style == 4 then
        fx.fill = ParticleManager:CreateParticle(MP_ZONE_PARTICLE, PATTACH_ABSORIGIN_FOLLOW, caster)
        ParticleManager:SetParticleControl(fx.fill, 1, Vector(radius, 0, 0))
    end

    print("[gravity] zone style=" .. style .. " ring=" .. tostring(fx.ring or -1) .. " fill=" .. tostring(fx.fill or -1))
    return fx
end

-- =====================================================================
-- SHARED STACK COUNTER
-- =====================================================================

modifier_mp_stack_counter = class({})
function modifier_mp_stack_counter:IsDebuff() return true end
function modifier_mp_stack_counter:IsPurgable() return false end
function modifier_mp_stack_counter:RemoveOnDeath() return true end
function modifier_mp_stack_counter:DeclareFunctions() return {MODIFIER_PROPERTY_MOVESPEED_BONUS_PERCENTAGE} end
function modifier_mp_stack_counter:GetModifierMoveSpeedBonus_Percentage()
    local caster   = self:GetCaster()
    local perStack = GetInnateValue(caster, "stack_slow", 1)
    local cap      = GetInnateValue(caster, "max_slow", 80)
    return -math.min(cap, self:GetStackCount() * perStack)
end

-- =====================================================================
-- INNATE: SLIPPERY TYPE
-- =====================================================================

modifier_mp_innate_aura = class({})
function modifier_mp_innate_aura:IsHidden() return true end
function modifier_mp_innate_aura:IsPurgable() return false end
function modifier_mp_innate_aura:IsAura() return true end
function modifier_mp_innate_aura:DeclareFunctions() return {MODIFIER_PROPERTY_STATUS_RESISTANCE_STACKING} end

function modifier_mp_innate_aura:GetModifierStatusResistanceStacking()
    local ability = self:GetAbility()
    local perLvl = ability and ability:GetSpecialValueFor("status_resistance_per_level") or 2
    local cap    = ability and ability:GetSpecialValueFor("status_resistance_cap") or 50
    return math.min(cap, self:GetParent():GetLevel() * perLvl)
end

function modifier_mp_innate_aura:GetAuraRadius()
    local ability = self:GetAbility()
    return ability and ability:GetSpecialValueFor("aura_radius") or 600
end
function modifier_mp_innate_aura:GetAuraSearchTeam() return DOTA_UNIT_TARGET_TEAM_ENEMY end
function modifier_mp_innate_aura:GetAuraSearchType() return DOTA_UNIT_TARGET_HERO end
function modifier_mp_innate_aura:GetAuraSearchFlags() return DOTA_UNIT_TARGET_FLAG_MAGIC_IMMUNE_ENEMIES end
function modifier_mp_innate_aura:GetModifierAura() return "modifier_mp_innate_aura_target" end

modifier_mp_innate_aura_target = class({})
function modifier_mp_innate_aura_target:IsHidden() return true end
function modifier_mp_innate_aura_target:IsPurgable() return false end
function modifier_mp_innate_aura_target:OnCreated()
    if IsServer() then self:StartIntervalThink(1.0); self:ApplyTick() end
end
function modifier_mp_innate_aura_target:ApplyTick()
    local caster = self:GetCaster()
    if not caster or caster:IsNull() then return end
    local lvl = caster:GetLevel()
    local stacks = 1
    if     lvl >= 25 then stacks = 6
    elseif lvl >= 20 then stacks = 5
    elseif lvl >= 15 then stacks = 4
    elseif lvl >= 10 then stacks = 3
    elseif lvl >= 5  then stacks = 2 end
    AddStacks(caster, self:GetParent(), stacks, self:GetAbility())
end
function modifier_mp_innate_aura_target:OnIntervalThink() self:ApplyTick() end

modifier_mp_status_resistance = class({})
function modifier_mp_status_resistance:IsHidden() return true end
function modifier_mp_status_resistance:IsPurgable() return false end
function modifier_mp_status_resistance:DeclareFunctions() return {MODIFIER_PROPERTY_STATUS_RESISTANCE_STACKING} end
function modifier_mp_status_resistance:GetModifierStatusResistanceStacking()
    local ability = self:GetParent():FindAbilityByName("mp_slippery_type")
    local perLvl = ability and ability:GetSpecialValueFor("status_resistance_per_level") or 2
    local cap    = ability and ability:GetSpecialValueFor("status_resistance_cap") or 50
    return math.min(cap, self:GetParent():GetLevel() * perLvl)
end

function mp_slippery_type:GetIntrinsicModifierName() return "modifier_mp_innate_aura" end

-- =====================================================================
-- E: FRUIT ATTACK
-- =====================================================================

function mp_fruit_attack:OnProjectileHit(target, location)
    if not IsServer() or not location then return true end
    local caster = self:GetCaster()
    if not caster or caster:IsNull() then return true end

    local dmg    = self:GetSpecialValueFor("orange_damage")
    local stacks = self:GetSpecialValueFor("orange_stacks")
    local radius = self:GetSpecialValueFor("orange_radius")

    for _, enemy in pairs(FindEnemyHeroes(caster, location, radius, true)) do
        DealDamageWithPopup(enemy, caster, dmg, DAMAGE_TYPE_PURE, self)
        AddStacks(caster, enemy, stacks, self)
    end
    EmitSoundOnLocationWithCaster(location, "Hero_Techies.LandMine.Plant", caster)
    return true
end

function mp_fruit_attack:GetBehavior()
    return DOTA_ABILITY_BEHAVIOR_POINT + DOTA_ABILITY_BEHAVIOR_AUTOCAST + DOTA_ABILITY_BEHAVIOR_CHANNELLED
end
function mp_fruit_attack:GetChannelTime()
    return self:GetAutoCastState() and 1.0 or 0.0
end

function mp_fruit_attack:OnSpellStart()
    if self:GetAutoCastState() then
        self.mp_scatter_elapsed = 0
        self.mp_scatter_count = 0
        self.mp_origin = self:GetCaster():GetAbsOrigin()
        return
    end
    local caster = self:GetCaster()
    local point = self:GetCursorPosition()
    local origin = caster:GetAbsOrigin()
    local delta = point - origin
    local maxRange = self:GetSpecialValueFor("orange_range")
    local distance = math.min(delta:Length2D(), maxRange)
    local direction = delta:Normalized()
    if direction:Length2D() < 0.01 then direction = caster:GetForwardVector() end

    ProjectileManager:CreateLinearProjectile({
        Ability = self,
        EffectName = MP_FRUIT_PARTICLE,
        vSpawnOrigin = origin + Vector(0, 0, 60),
        vVelocity = direction * self:GetSpecialValueFor("orange_speed"),
        fDistance = distance,
        fStartRadius = 24,
        fEndRadius = 24,
        iUnitTargetTeam = DOTA_UNIT_TARGET_TEAM_NONE,
        iUnitTargetType = DOTA_UNIT_TARGET_NONE,
        iUnitTargetFlags = DOTA_UNIT_TARGET_FLAG_NONE,
        bDeleteOnHit = false,
        bProvidesVision = false
    })
end

function mp_fruit_attack:OnChannelThink(dt)
    self.mp_scatter_elapsed = self.mp_scatter_elapsed + dt

    local maxCount = self:GetSpecialValueFor("kiwi_count")
    local scatter  = self:GetSpecialValueFor("kiwi_scatter_radius")
    local lifetime = self:GetSpecialValueFor("kiwi_lifetime")

    local desired = math.min(maxCount, math.floor(self.mp_scatter_elapsed * maxCount) + 1)
    while self.mp_scatter_count < desired do
        self.mp_scatter_count = self.mp_scatter_count + 1
        local angle = RandomFloat(0, 2 * math.pi)
        local radius = scatter * math.sqrt(RandomFloat(0, 1))
        local pos = self.mp_origin + Vector(math.cos(angle) * radius, math.sin(angle) * radius, 0)
        CreateModifierThinker(self:GetCaster(), self, "modifier_mp_kiwi_trap",
            {duration = lifetime}, pos, self:GetCaster():GetTeamNumber(), false)
    end
end

function mp_fruit_attack:OnChannelFinish(interrupted)
    -- Already scattered kiwis intentionally remain on the ground if the cast is interrupted.
end

modifier_mp_kiwi_trap = class({})
function modifier_mp_kiwi_trap:IsHidden() return false end
function modifier_mp_kiwi_trap:IsPurgable() return false end

function modifier_mp_kiwi_trap:OnCreated()
    if not IsServer() then return end
    local thinker = self:GetParent()
    local pos     = thinker:GetAbsOrigin()
    local ability = self:GetAbility()

    local triggerRadius = ability and ability:GetSpecialValueFor("kiwi_trigger_radius") or 110
    if triggerRadius <= 0 then triggerRadius = 110 end

    self.p_fruit = ParticleManager:CreateParticle(MP_FRUIT_PARTICLE, PATTACH_CUSTOMORIGIN, thinker)
    ParticleManager:SetParticleControl(self.p_fruit, 0, pos + Vector(0, 0, 12))

    self.fx = CreateRadiusIndicator(thinker, pos, triggerRadius,
        MP_KIWI_SHOW_ZONE and MP_ZONE_PARTICLE or nil)

    self:StartIntervalThink(0.03)
end

function modifier_mp_kiwi_trap:OnIntervalThink()
    local thinker = self:GetParent()
    local caster  = self:GetCaster()
    if not caster or caster:IsNull() then self:Destroy(); return end

    local ability       = self:GetAbility()
    local triggerRadius = ability and ability:GetSpecialValueFor("kiwi_trigger_radius") or 110
    local dmg           = ability and ability:GetSpecialValueFor("kiwi_damage") or 90
    local rootDur       = ability and ability:GetSpecialValueFor("kiwi_root_duration") or 0.75
    local stacks        = ability and ability:GetSpecialValueFor("kiwi_stacks") or 2
    if triggerRadius <= 0 then triggerRadius = 110 end
    if stacks <= 0 then stacks = 2 end

    local units = FindUnitsInRadius(caster:GetTeamNumber(), thinker:GetAbsOrigin(), nil, triggerRadius,
        DOTA_UNIT_TARGET_TEAM_ENEMY, DOTA_UNIT_TARGET_HERO + DOTA_UNIT_TARGET_BASIC,
        DOTA_UNIT_TARGET_FLAG_NONE, FIND_ANY_ORDER, false)

    for _, enemy in pairs(units) do
        if not enemy:IsMagicImmune() and not enemy:IsInvulnerable() then
            DealDamageWithPopup(enemy, caster, dmg, DAMAGE_TYPE_MAGICAL, ability)
            AddStacks(caster, enemy, stacks, ability)
            enemy:AddNewModifier(caster, ability, "modifier_mp_kiwi_root", {duration = rootDur})
            EmitSoundOnLocationWithCaster(thinker:GetAbsOrigin(), "Hero_Techies.LandMine.Plant", caster)
            self:Destroy()
            return
        end
    end
end

function modifier_mp_kiwi_trap:OnDestroy()
    if not IsServer() then return end
    if self.p_fruit then
        ParticleManager:DestroyParticle(self.p_fruit, true)
        ParticleManager:ReleaseParticleIndex(self.p_fruit)
        self.p_fruit = nil
    end
    DestroyRadiusIndicator(self.fx)
    self.fx = nil

    local thinker = self:GetParent()
    if thinker and not thinker:IsNull() then UTIL_Remove(thinker) end
end

modifier_mp_kiwi_root = class({})
function modifier_mp_kiwi_root:IsDebuff() return true end
function modifier_mp_kiwi_root:IsPurgable() return true end
function modifier_mp_kiwi_root:CheckState() return {[MODIFIER_STATE_ROOTED] = true} end

-- =====================================================================
-- Q: WET DASH
-- =====================================================================

function mp_wet_dash:GetChannelTime()
    local dist = self:GetSpecialValueFor("distance")
    local spd  = self:GetSpecialValueFor("speed")
    return dist / spd
end

function mp_wet_dash:OnSpellStart()
    local caster = self:GetCaster()
    local direction = (self:GetCursorPosition() - caster:GetAbsOrigin()):Normalized()
    if direction:Length2D() < 0.01 then direction = caster:GetForwardVector() end
    self.mp_direction = direction
    self.mp_travelled = 0
    self.mp_hit = {}
    self.mp_last = caster:GetAbsOrigin()
    caster:StartGesture(ACT_DOTA_CAST_ABILITY_1)
end

function mp_wet_dash:OnChannelThink(dt)
    local caster = self:GetCaster()
    if not caster or caster:IsNull() or not caster:IsAlive() then return end

    local distance = self:GetSpecialValueFor("distance")
    local speed    = self:GetSpecialValueFor("speed")
    local stacks   = self:GetSpecialValueFor("stacks")

    local step = math.min(speed * dt, distance - self.mp_travelled)
    if step <= 0 then caster:InterruptChannel(); return end
    local nextPos = caster:GetAbsOrigin() + self.mp_direction * step
    nextPos.z = GetGroundHeight(nextPos, caster)
    caster:SetAbsOrigin(nextPos)

    local touched = FindUnitsInLine(caster:GetTeamNumber(), self.mp_last, nextPos, nil, 100,
        DOTA_UNIT_TARGET_TEAM_ENEMY, DOTA_UNIT_TARGET_HERO, DOTA_UNIT_TARGET_FLAG_NONE)
    for _, enemy in pairs(touched) do
        local idx = enemy:entindex()
        if not self.mp_hit[idx] then
            self.mp_hit[idx] = true
            AddStacks(caster, enemy, stacks, self)
        end
    end
    self.mp_last = nextPos
    self.mp_travelled = self.mp_travelled + step
    if self.mp_travelled >= distance then caster:InterruptChannel() end
end

function mp_wet_dash:OnChannelFinish(interrupted)
    local caster = self:GetCaster()
    if caster and not caster:IsNull() then
        FindClearSpaceForUnit(caster, caster:GetAbsOrigin(), true)
    end
end

-- =====================================================================
-- W: GRAVITY POTION — круг едет за героем, 2 сек. на побег, потом стяжка
-- =====================================================================

function mp_gravity_potion:OnSpellStart()
    local caster = self:GetCaster()

    local delay       = self:GetSpecialValueFor("delay")
    local radius      = self:GetSpecialValueFor("radius")
    local speed       = self:GetSpecialValueFor("pull_speed")
    local finalRadius = self:GetSpecialValueFor("pull_final_radius")
    local maxPull     = self:GetSpecialValueFor("pull_max_duration")

    if delay       <= 0 then delay       = 2    end
    if radius      <= 0 then radius      = 1100 end
    if speed       <= 0 then speed       = 900  end
    if finalRadius <= 0 then finalRadius = 130  end
    if maxPull     <= 0 then maxPull     = 4    end

    EmitSoundOn("Hero_Alchemist.UnstableConcoction.Throw", caster)

    local zone = CreateGravityZone(caster, radius)

    local startTime = GameRules:GetGameTime()
    local ability   = self

    GameRules:GetGameModeEntity():SetContextThink(DoUniqueString("mp_gravity_potion"), function()
        if not caster or caster:IsNull() or not caster:IsAlive() then
            DestroyRadiusIndicator(zone)
            return nil
        end

        if GameRules:GetGameTime() - startTime < delay then return 0.03 end

        DestroyRadiusIndicator(zone)
        zone = nil

        local center = caster:GetAbsOrigin()
        local enemies = {}
        for _, enemy in pairs(FindEnemyHeroes(caster, center, radius, true)) do
            if enemy:IsAlive() and not enemy:IsInvulnerable() and not enemy:IsMagicImmune() then
                table.insert(enemies, enemy)
            end
        end
        print("[gravity] targets after delay: " .. #enemies)

        for i, enemy in ipairs(enemies) do
            enemy:AddNewModifier(caster, ability, "modifier_mp_gravity_pull", {
                duration     = maxPull,
                speed        = speed,
                angle        = (i - 1) * (2 * math.pi / #enemies),
                final_radius = finalRadius + ((i % 2 == 0) and 30 or 0),
            })
        end
        return nil
    end, 0.03)
end

modifier_mp_gravity_pull = class({})

function modifier_mp_gravity_pull:IsHidden() return false end
function modifier_mp_gravity_pull:IsDebuff() return true end
function modifier_mp_gravity_pull:IsPurgable() return false end
function modifier_mp_gravity_pull:RemoveOnDeath() return true end
function modifier_mp_gravity_pull:GetTextureName() return "alchemist_unstable_concoction_throw" end
function modifier_mp_gravity_pull:GetEffectName()
    return "particles/units/heroes/hero_enigma/enigma_malefice.vpcf"
end
function modifier_mp_gravity_pull:GetEffectAttachType() return PATTACH_OVERHEAD_FOLLOW end

function modifier_mp_gravity_pull:CheckState()
    return {
        [MODIFIER_STATE_ROOTED]   = true,
        [MODIFIER_STATE_DISARMED] = true,
        [MODIFIER_STATE_SILENCED] = true,
        [MODIFIER_STATE_MUTED]    = true,
    }
end

function modifier_mp_gravity_pull:OnCreated(kv)
    self.speed        = tonumber(kv.speed) or 900
    self.angle        = tonumber(kv.angle) or 0
    self.final_radius = tonumber(kv.final_radius) or 130
    if self.speed <= 0 then self.speed = 900 end
    if self.final_radius <= 0 then self.final_radius = 130 end
    self.tick = 0.03
    if IsServer() then
        self:GetParent():Stop()
        self:GetParent():InterruptChannel()
        self:StartIntervalThink(self.tick)
    end
end

function modifier_mp_gravity_pull:OnRefresh(kv)
    self.speed        = tonumber(kv.speed) or self.speed
    self.angle        = tonumber(kv.angle) or self.angle
    self.final_radius = tonumber(kv.final_radius) or self.final_radius
    if self.speed <= 0 then self.speed = 900 end
    if self.final_radius <= 0 then self.final_radius = 130 end
    self:OnIntervalThink()
end

function modifier_mp_gravity_pull:OnIntervalThink()
    if not IsServer() then return end
    local parent = self:GetParent()
    local caster = self:GetCaster()
    if not caster or caster:IsNull() or not caster:IsAlive() or not parent:IsAlive() then
        self:Destroy()
        return
    end

    local dest = caster:GetAbsOrigin()
        + Vector(math.cos(self.angle) * self.final_radius, math.sin(self.angle) * self.final_radius, 0)
    local pos = parent:GetAbsOrigin()
    local to  = dest - pos
    to.z = 0
    local dist = to:Length2D()
    local step = self.speed * self.tick

    if dist <= math.max(step, 10) then
        dest.z = GetGroundHeight(dest, parent)
        parent:SetAbsOrigin(dest)
        self:Destroy()
        return
    end

    local newPos = pos + to:Normalized() * step
    newPos.z = GetGroundHeight(newPos, parent)
    parent:SetAbsOrigin(newPos)
end

function modifier_mp_gravity_pull:OnDestroy()
    if not IsServer() then return end
    local parent = self:GetParent()
    if parent and not parent:IsNull() then
        FindClearSpaceForUnit(parent, parent:GetAbsOrigin(), true)
    end
end

-- =====================================================================
-- D: SPIT
-- =====================================================================

function mp_spit:OnProjectileHit(target, location)
    if not IsServer() or not target or target:IsNull() or not IsEnemyHero(self:GetCaster(), target) then
        return true
    end
    local caster = self:GetCaster()
    local base   = self:GetSpecialValueFor("base_damage")
    local per    = self:GetSpecialValueFor("damage_per_stack")
    local rad    = self:GetSpecialValueFor("splash_radius")

    for _, enemy in pairs(FindEnemyHeroes(caster, target:GetAbsOrigin(), rad, true)) do
        local mod = enemy:FindModifierByName("modifier_mp_stack_counter")
        local n = mod and mod:GetStackCount() or 0
        DealDamageWithPopup(enemy, caster, base + per * n, DAMAGE_TYPE_MAGICAL, self)
        if mod then mod:Destroy() end
    end
    return true
end

function mp_spit:OnSpellStart()
    local caster = self:GetCaster()
    local target = self:GetCursorTarget()
    if not target or target:IsNull() or not IsEnemyHero(caster, target) then return end
    ProjectileManager:CreateTrackingProjectile({
        Target = target,
        Source = caster,
        Ability = self,
        EffectName = "particles/units/heroes/hero_bristleback/bristleback_viscous_nasal_goo.vpcf",
        iMoveSpeed = self:GetSpecialValueFor("projectile_speed"),
        bDodgeable = false,
        bVisibleToEnemies = true,
        bProvidesVision = false
    })
end

-- =====================================================================
-- R: RAGEBAIT
-- =====================================================================

function mp_ragebait:OnSpellStart()
    local caster = self:GetCaster()
    local duration = self:GetSpecialValueFor("duration")
    local reduction = self:GetSpecialValueFor("damage_reduction")

    caster:AddNewModifier(caster, self, "modifier_mp_ragebait_reduction",
        {duration = duration, reduction = reduction})

    EmitGlobalSound("Hero_Axe.BerserkersCall")

    local enemies = FindEnemyHeroes(caster, caster:GetAbsOrigin(), 25000, true)
    for _, enemy in pairs(enemies) do
        if not enemy:IsNull() and enemy:IsRealHero() and enemy:IsAlive() and not enemy:IsInvulnerable() then
            enemy:AddNewModifier(caster, self, "modifier_mp_ragebait",
                {duration = duration, caster_entindex = caster:entindex()})
        end
    end
end

modifier_mp_ragebait_reduction = class({})
function modifier_mp_ragebait_reduction:IsHidden() return false end
function modifier_mp_ragebait_reduction:IsPurgable() return false end
function modifier_mp_ragebait_reduction:DeclareFunctions() return {MODIFIER_PROPERTY_INCOMING_DAMAGE_PERCENTAGE} end
function modifier_mp_ragebait_reduction:GetModifierIncomingDamage_Percentage() return -self.reduction end
function modifier_mp_ragebait_reduction:OnCreated(kv) self.reduction = tonumber(kv.reduction) or 30 end

modifier_mp_ragebait = class({})
function modifier_mp_ragebait:IsDebuff() return true end
function modifier_mp_ragebait:IsPurgable() return false end
function modifier_mp_ragebait:RemoveOnDeath() return true end
function modifier_mp_ragebait:GetPriority() return MODIFIER_PRIORITY_ULTRA end
function modifier_mp_ragebait:DeclareFunctions() return {MODIFIER_EVENT_ON_DEATH} end
function modifier_mp_ragebait:OnDeath(params)
    if not IsServer() then return end
    local caster = self.caster_entindex and EntIndexToHScript(self.caster_entindex) or nil
    if caster and params.unit == caster then self:Destroy() end
end
function modifier_mp_ragebait:CheckState()
    return {
        [MODIFIER_STATE_TAUNTED]  = true,
        [MODIFIER_STATE_SILENCED] = true,
        [MODIFIER_STATE_MUTED]    = true,
        [MODIFIER_STATE_STUNNED]  = false,
        [MODIFIER_STATE_ROOTED]   = false,
        [MODIFIER_STATE_DISARMED] = false
    }
end
function modifier_mp_ragebait:OnCreated(kv)
    self.caster_entindex = tonumber(kv.caster_entindex)
    if IsServer() then
        self:StartIntervalThink(0.2)
        self:IssueForcedOrder()
    end
end
function modifier_mp_ragebait:OnIntervalThink() self:IssueForcedOrder() end
function modifier_mp_ragebait:IssueForcedOrder()
    local parent = self:GetParent()
    local caster = self.caster_entindex and EntIndexToHScript(self.caster_entindex) or nil
    if not caster or caster:IsNull() or not caster:IsAlive() then self:Destroy(); return end
    if not parent or parent:IsNull() or not parent:IsAlive() then return end
    ExecuteOrderFromTable({
        UnitIndex = parent:entindex(),
        OrderType = DOTA_UNIT_ORDER_ATTACK_TARGET,
        TargetIndex = caster:entindex(),
        Queue = false
    })
end

-- =====================================================================
-- DEBUG: переключение вида зоны W прямо в игре (не требует рестарта)
--   -wzone 1  красное кольцо
--   -wzone 2  красная лужа (Blood Rite)
--   -wzone 3  оба сразу
--   -wzone 4  зелёная лужа (запасной, точно рабочий партикл)
--   -wtest    показать зону на 4 секунды без каста W
-- =====================================================================
if IsServer() then
    ListenToGameEvent("player_chat", function(event)
        local text = string.lower(event.text or "")

        local n = string.match(text, "^%-wzone%s*(%d)")
        if n then
            MP_GRAVITY_ZONE_STYLE = math.max(1, math.min(4, tonumber(n)))
            Say(nil, "[gravity] стиль зоны W = " .. MP_GRAVITY_ZONE_STYLE, false)
            return
        end

        if text == "-wtest" then
            local hero = PlayerResource:GetSelectedHeroEntity(event.playerid)
            if not hero or hero:IsNull() then return end
            local ability = hero:FindAbilityByName("mp_gravity_potion")
            local radius = ability and ability:GetSpecialValueFor("radius") or 1100
            if radius <= 0 then radius = 1100 end
            local fx = CreateGravityZone(hero, radius)
            GameRules:GetGameModeEntity():SetContextThink(DoUniqueString("mp_wtest"), function()
                DestroyRadiusIndicator(fx)
                return nil
            end, 4.0)
        end
    end, nil)
end