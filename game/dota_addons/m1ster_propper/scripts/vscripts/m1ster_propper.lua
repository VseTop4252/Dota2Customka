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
LinkLuaModifier("modifier_mp_clean_form", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_form_scatter", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)

mp_wet_dash = class({})
mp_gravity_potion = class({})
mp_fruit_attack = class({})
mp_spit = class({})
mp_ragebait = class({})
mp_clean_form = class({})
mp_slippery_type = class({})

-- =====================================================================
-- VISUAL SETTINGS
-- =====================================================================
-- Зона W: плотное кольцо капель вокруг ГЕРОЯ, пересобирается без мигания.
local MP_ZONE_DOT_PARTICLE = "particles/units/heroes/hero_bristleback/bristleback_viscous_nasal_goo.vpcf"
local MP_ZONE_DOT_SPACING  = 50
local MP_ZONE_DOT_MIN      = 24
local MP_ZONE_DOT_MAX      = 120
local MP_ZONE_REFRESH      = 0.3
local MP_ZONE_OVERLAP      = 0.12

-- Киви: постоянная лужа = радиус срабатывания.
-- TODO (потом): заменить на 3D-модель автора (prop_dynamic + PrecacheModel).
local MP_KIWI_PARTICLE  = "particles/units/heroes/hero_alchemist/alchemist_acid_spray.vpcf"
local MP_KIWI_SHOW_ZONE = true

-- Подсветка формы (масштаб модели работает и без партиклов)
local MP_FORM_EFFECT = "particles/units/heroes/hero_alchemist/alchemist_acid_spray.vpcf"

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
    ApplyDamage({ victim = victim, attacker = attacker, damage = damage, damage_type = damage_type, ability = ability })
    SendOverheadEventMessage(nil, OVERHEAD_ALERT_DAMAGE, victim, damage, nil)
end

local function SpecialOr(ability, key, default)
    local v = ability:GetSpecialValueFor(key)
    if not v or v <= 0 then return default end
    return v
end

local function IsInForm(unit)
    return unit and not unit:IsNull() and unit:HasModifier("modifier_mp_clean_form")
end

-- значение form_* из KV этой же способности; nil, если герой не в форме
local function FormSpecial(ability, key, default)
    if not ability then return nil end
    if not IsInForm(ability:GetCaster()) then return nil end
    local v = ability:GetSpecialValueFor("form_" .. key)
    if not v or v <= 0 then return default end
    return v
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
        -- ability = nil: иначе HUD наследует иконку и НАЗВАНИЕ способности-источника
        mod = target:AddNewModifier(caster, nil, "modifier_mp_stack_counter", {duration = expire})
    else
        mod:SetDuration(expire, true)
    end

    if mod then
        local newCount = mod:GetStackCount() + amount
        mod:SetStackCount(newCount)
        SendOverheadEventMessage(nil, OVERHEAD_ALERT_BONUS_SPELL_DAMAGE, target, newCount, nil)
    end
end

local function SafeCreate(particle, owner)
    if not particle or particle == "" then return nil end
    local ok, p = pcall(function() return ParticleManager:CreateParticle(particle, PATTACH_CUSTOMORIGIN, owner) end)
    if not ok or not p or p < 0 then return nil end
    return p
end

local function DestroyFx(p)
    if not p then return end
    pcall(function()
        ParticleManager:DestroyParticle(p, true)
        ParticleManager:ReleaseParticleIndex(p)
    end)
end

local function CreatePuddle(owner, pos, radius)
    local p = SafeCreate(MP_KIWI_PARTICLE, owner)
    if not p then return nil end
    ParticleManager:SetParticleControl(p, 0, pos)
    ParticleManager:SetParticleControl(p, 1, Vector(radius, 0, 0))
    return p
end

-- =====================================================================
-- ZONE: кольцо капель на земле, без мигания
-- =====================================================================

local function ZoneDotCount(radius)
    local circ = 2 * math.pi * radius
    return math.min(MP_ZONE_DOT_MAX, math.max(MP_ZONE_DOT_MIN, math.floor(circ / MP_ZONE_DOT_SPACING)))
end

local function ZoneDotPosition(caster, center, radius, i, n)
    local a = (i - 1) * (2 * math.pi / n)
    local pos = center + Vector(math.cos(a) * radius, math.sin(a) * radius, 0)
    pos.z = GetGroundHeight(pos, caster) + 12
    return pos
end

local function ZoneBuild(caster, radius)
    local n = ZoneDotCount(radius)
    local center = caster:GetAbsOrigin()
    local zone = {handles = {}, radius = radius, born = GameRules:GetGameTime()}
    for i = 1, n do
        local p = SafeCreate(MP_ZONE_DOT_PARTICLE, caster)
        if p then
            ParticleManager:SetParticleControl(p, 0, ZoneDotPosition(caster, center, radius, i, n))
            zone.handles[i] = p
        end
    end
    return zone
end

local function ZoneDestroy(zone)
    if not zone then return end
    for _, p in pairs(zone.handles) do DestroyFx(p) end
    zone.handles = {}
end

local function ZoneSwap(state, caster, radius)
    if state.zone then
        state.old = state.zone
        state.oldDieAt = GameRules:GetGameTime() + MP_ZONE_OVERLAP
    end
    state.zone = ZoneBuild(caster, radius)
end

local function ZoneTick(state)
    if state.old and GameRules:GetGameTime() >= state.oldDieAt then
        ZoneDestroy(state.old)
        state.old = nil
    end
end

local function ZoneKill(state)
    ZoneDestroy(state.zone); state.zone = nil
    ZoneDestroy(state.old);  state.old = nil
end

-- =====================================================================
-- KIWI
-- =====================================================================

local function KiwiParams(ability)
    local count    = SpecialOr(ability, "kiwi_count", 20)
    local scatter  = SpecialOr(ability, "kiwi_scatter_radius", 500)
    local lifetime = SpecialOr(ability, "kiwi_lifetime", 10)
    local trigger  = SpecialOr(ability, "kiwi_trigger_radius", 110)
    local damage   = SpecialOr(ability, "kiwi_damage", 90)
    local root     = SpecialOr(ability, "kiwi_root_duration", 0.75)
    local stacks   = SpecialOr(ability, "kiwi_stacks", 2)

    local fc = FormSpecial(ability, "kiwi_count", 0)
    if fc then count = math.floor(fc) end
    local ft = FormSpecial(ability, "kiwi_trigger_radius", 0)
    if ft then trigger = ft end

    return count, scatter, lifetime, trigger, damage, root, stacks
end

local function SpawnKiwi(caster, ability, origin, scatter, lifetime, trigger, damage, root, stacks)
    local angle = RandomFloat(0, 2 * math.pi)
    local r = scatter * math.sqrt(RandomFloat(0, 1))
    local pos = origin + Vector(math.cos(angle) * r, math.sin(angle) * r, 0)
    pos.z = GetGroundHeight(pos, caster)
    CreateModifierThinker(caster, ability, "modifier_mp_kiwi_trap", {
        duration = lifetime,
        trigger_radius = trigger,
        damage = damage,
        root = root,
        stacks = stacks,
    }, pos, caster:GetTeamNumber(), false)
end

-- =====================================================================
-- SHARED STACK COUNTER (иконка гу + число стаков над HP)
-- =====================================================================

modifier_mp_stack_counter = class({})
function modifier_mp_stack_counter:IsHidden() return false end
function modifier_mp_stack_counter:IsDebuff() return true end
function modifier_mp_stack_counter:IsPurgable() return false end
function modifier_mp_stack_counter:RemoveOnDeath() return true end
function modifier_mp_stack_counter:GetTextureName() return "bristleback_viscous_nasal_goo" end
function modifier_mp_stack_counter:DeclareFunctions() return {MODIFIER_PROPERTY_MOVESPEED_BONUS_PERCENTAGE} end
function modifier_mp_stack_counter:GetModifierMoveSpeedBonus_Percentage()
    local caster = self:GetCaster()
    local perStack, cap = 1, 80
    if caster and not caster:IsNull() then
        local innate = caster:FindAbilityByName("mp_slippery_type")
        if innate then
            local s = innate:GetSpecialValueFor("stack_slow")
            local c = innate:GetSpecialValueFor("max_slow")
            if s and s > 0 then perStack = s end
            if c and c > 0 then cap = c end
        end
    end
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
    local perLvl = ability and SpecialOr(ability, "status_resistance_per_level", 2) or 2
    local cap    = ability and SpecialOr(ability, "status_resistance_cap", 50) or 50
    return math.min(cap, self:GetParent():GetLevel() * perLvl)
end

function modifier_mp_innate_aura:GetAuraRadius()
    local ability = self:GetAbility()
    if not ability then return 600 end
    local formRadius = FormSpecial(ability, "aura_radius", 0)
    if formRadius then return formRadius end
    return SpecialOr(ability, "aura_radius", 600)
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

    local ability = self:GetAbility()
    local mult = ability and FormSpecial(ability, "stack_mult", 1)
    if mult then stacks = math.floor(stacks * mult) end

    AddStacks(caster, self:GetParent(), stacks, ability)
end
function modifier_mp_innate_aura_target:OnIntervalThink() self:ApplyTick() end

modifier_mp_status_resistance = class({})
function modifier_mp_status_resistance:IsHidden() return true end
function modifier_mp_status_resistance:IsPurgable() return false end
function modifier_mp_status_resistance:DeclareFunctions() return {MODIFIER_PROPERTY_STATUS_RESISTANCE_STACKING} end
function modifier_mp_status_resistance:GetModifierStatusResistanceStacking()
    local ability = self:GetParent():FindAbilityByName("mp_slippery_type")
    local perLvl = ability and SpecialOr(ability, "status_resistance_per_level", 2) or 2
    local cap    = ability and SpecialOr(ability, "status_resistance_cap", 50) or 50
    return math.min(cap, self:GetParent():GetLevel() * perLvl)
end

function mp_slippery_type:GetIntrinsicModifierName() return "modifier_mp_innate_aura" end

-- =====================================================================
-- E: FRUIT ATTACK
-- Апельсин обычно; киви-шторм по Alt-касту (или автокасту).
-- В форме: апельсин + киви одним кастом, без канала.
-- =====================================================================

function mp_fruit_attack:OnProjectileHit(target, location)
    if not IsServer() or not location then return true end
    local caster = self:GetCaster()
    if not caster or caster:IsNull() then return true end

    local dmg     = SpecialOr(self, "orange_damage", 200)
    local stacks  = SpecialOr(self, "orange_stacks", 3)
    local radius  = SpecialOr(self, "orange_radius", 400)
    local rootDur = SpecialOr(self, "orange_root_duration", 0.8)

    local mult = FormSpecial(self, "orange_root_mult", 1)
    if mult then rootDur = rootDur * mult end

    for _, enemy in pairs(FindEnemyHeroes(caster, location, radius, true)) do
        DealDamageWithPopup(enemy, caster, dmg, DAMAGE_TYPE_PURE, self)
        AddStacks(caster, enemy, stacks, self)
        -- урон сквозь BKB, обездвиживание — нет
        if not enemy:IsMagicImmune() and not enemy:IsInvulnerable() then
            enemy:AddNewModifier(caster, self, "modifier_mp_kiwi_root", {duration = rootDur})
        end
    end
    EmitSoundOnLocationWithCaster(location, "Hero_Techies.LandMine.Plant", caster)
    return true
end

function mp_fruit_attack:GetBehavior()
    local b = DOTA_ABILITY_BEHAVIOR_POINT + DOTA_ABILITY_BEHAVIOR_AUTOCAST + DOTA_ABILITY_BEHAVIOR_CHANNELLED
    if DOTA_ABILITY_BEHAVIOR_ALT_CASTABLE then
        b = b + DOTA_ABILITY_BEHAVIOR_ALT_CASTABLE
    end
    return b
end

-- Диагностика: один раз печатает, какие методы каста есть в билде
function mp_fruit_attack:ProbeCastModes()
    if self.mp_probed then return end
    self.mp_probed = true
    local names = { "IsAltCast", "GetAltCastState", "GetAutoCastState", "GetToggleState" }
    for _, n in ipairs(names) do
        print("[fruit] " .. n .. " exists = " .. tostring(self[n] ~= nil))
    end
    print("[fruit] ALT_CASTABLE flag = " .. tostring(DOTA_ABILITY_BEHAVIOR_ALT_CASTABLE ~= nil))
end

-- Alt-каст -> автокаст. Все вызовы через pcall.
function mp_fruit_attack:IsKiwiCast()
    local probes = { "IsAltCast", "GetAltCastState", "GetAutoCastState" }
    for _, name in ipairs(probes) do
        local fn = self[name]
        if fn then
            local ok, res = pcall(fn, self)
            if ok and res then
                if not self.mp_mode_logged then
                    self.mp_mode_logged = true
                    print("[fruit] kiwi mode via " .. name)
                end
                return true
            end
        end
    end
    return false
end

function mp_fruit_attack:GetChannelTime()
    if IsInForm(self:GetCaster()) then return 0.0 end
    return self:IsKiwiCast() and 1.0 or 0.0
end

function mp_fruit_attack:ThrowOrange()
    local caster = self:GetCaster()
    local point = self:GetCursorPosition()
    local origin = caster:GetAbsOrigin()
    local delta = point - origin
    local maxRange = SpecialOr(self, "orange_range", 1000)
    local distance = math.min(delta:Length2D(), maxRange)
    local direction = delta:Normalized()
    if direction:Length2D() < 0.01 then direction = caster:GetForwardVector() end

    ProjectileManager:CreateLinearProjectile({
        Ability = self,
        EffectName = "particles/units/heroes/hero_bristleback/bristleback_viscous_nasal_goo.vpcf",
        vSpawnOrigin = origin + Vector(0, 0, 60),
        vVelocity = direction * SpecialOr(self, "orange_speed", 1200),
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

function mp_fruit_attack:OnSpellStart()
    local caster = self:GetCaster()
    self:ProbeCastModes()

    if IsInForm(caster) then
        self:ThrowOrange()
        local count, scatter, lifetime, trigger, damage, root, stacks = KiwiParams(self)
        caster:AddNewModifier(caster, self, "modifier_mp_form_scatter", {
            duration = 1.2,
            count = count, scatter = scatter, lifetime = lifetime,
            trigger = trigger, damage = damage, root = root, stacks = stacks,
        })
        return
    end

    if self:IsKiwiCast() then
        self.mp_scatter_elapsed = 0
        self.mp_scatter_count = 0
        self.mp_origin = caster:GetAbsOrigin()
        return
    end

    self:ThrowOrange()
end

function mp_fruit_attack:OnChannelThink(dt)
    self.mp_scatter_elapsed = (self.mp_scatter_elapsed or 0) + dt
    if not self.mp_origin then self.mp_origin = self:GetCaster():GetAbsOrigin() end

    local count, scatter, lifetime, trigger, damage, root, stacks = KiwiParams(self)
    local desired = math.min(count, math.floor(self.mp_scatter_elapsed * count) + 1)
    while (self.mp_scatter_count or 0) < desired do
        self.mp_scatter_count = (self.mp_scatter_count or 0) + 1
        SpawnKiwi(self:GetCaster(), self, self.mp_origin, scatter, lifetime, trigger, damage, root, stacks)
    end
end

function mp_fruit_attack:OnChannelFinish(interrupted)
    -- уже разбросанные киви остаются на земле
end

-- разброс киви без канала (форма)
modifier_mp_form_scatter = class({})
function modifier_mp_form_scatter:IsHidden() return true end
function modifier_mp_form_scatter:IsPurgable() return false end
function modifier_mp_form_scatter:OnCreated(kv)
    if not IsServer() then return end
    self.count    = tonumber(kv.count) or 30
    self.scatter  = tonumber(kv.scatter) or 500
    self.lifetime = tonumber(kv.lifetime) or 10
    self.trigger  = tonumber(kv.trigger) or 140
    self.damage   = tonumber(kv.damage) or 150
    self.root     = tonumber(kv.root) or 0.75
    self.stacks   = tonumber(kv.stacks) or 2
    self.origin   = self:GetCaster():GetAbsOrigin()
    self.spawned  = 0
    self.elapsed  = 0
    self:StartIntervalThink(0.05)
end
function modifier_mp_form_scatter:OnIntervalThink()
    if not IsServer() then return end
    self.elapsed = self.elapsed + 0.05
    local desired = math.min(self.count, math.floor(self.elapsed * self.count) + 1)
    while self.spawned < desired do
        self.spawned = self.spawned + 1
        SpawnKiwi(self:GetCaster(), self:GetAbility(), self.origin, self.scatter, self.lifetime,
            self.trigger, self.damage, self.root, self.stacks)
    end
    if self.spawned >= self.count then self:Destroy() end
end

modifier_mp_kiwi_trap = class({})
function modifier_mp_kiwi_trap:IsHidden() return false end
function modifier_mp_kiwi_trap:IsPurgable() return false end

function modifier_mp_kiwi_trap:OnCreated(kv)
    if not IsServer() then return end
    local thinker = self:GetParent()
    local pos     = thinker:GetAbsOrigin()
    local ability = self:GetAbility()

    self.trigger = tonumber(kv.trigger_radius) or (ability and SpecialOr(ability, "kiwi_trigger_radius", 110) or 110)
    self.damage  = tonumber(kv.damage) or (ability and SpecialOr(ability, "kiwi_damage", 90) or 90)
    self.root    = tonumber(kv.root) or (ability and SpecialOr(ability, "kiwi_root_duration", 0.75) or 0.75)
    self.stacks  = tonumber(kv.stacks) or (ability and SpecialOr(ability, "kiwi_stacks", 2) or 2)
    if self.trigger <= 0 then self.trigger = 110 end
    if self.stacks <= 0 then self.stacks = 2 end

    if MP_KIWI_SHOW_ZONE then
        self.p_zone = CreatePuddle(thinker, pos, self.trigger)
    end

    self:StartIntervalThink(0.03)
end

function modifier_mp_kiwi_trap:OnIntervalThink()
    local thinker = self:GetParent()
    local caster  = self:GetCaster()
    if not caster or caster:IsNull() then self:Destroy(); return end

    local units = FindUnitsInRadius(caster:GetTeamNumber(), thinker:GetAbsOrigin(), nil, self.trigger,
        DOTA_UNIT_TARGET_TEAM_ENEMY, DOTA_UNIT_TARGET_HERO + DOTA_UNIT_TARGET_BASIC,
        DOTA_UNIT_TARGET_FLAG_NONE, FIND_ANY_ORDER, false)

    for _, enemy in pairs(units) do
        if not enemy:IsMagicImmune() and not enemy:IsInvulnerable() then
            DealDamageWithPopup(enemy, caster, self.damage, DAMAGE_TYPE_MAGICAL, self:GetAbility())
            AddStacks(caster, enemy, self.stacks, self:GetAbility())
            enemy:AddNewModifier(caster, self:GetAbility(), "modifier_mp_kiwi_root", {duration = self.root})
            EmitSoundOnLocationWithCaster(thinker:GetAbsOrigin(), "Hero_Techies.LandMine.Plant", caster)
            self:Destroy()
            return
        end
    end
end

function modifier_mp_kiwi_trap:OnDestroy()
    if not IsServer() then return end
    DestroyFx(self.p_zone)
    self.p_zone = nil
    local thinker = self:GetParent()
    if thinker and not thinker:IsNull() then UTIL_Remove(thinker) end
end

modifier_mp_kiwi_root = class({})
function modifier_mp_kiwi_root:IsDebuff() return true end
function modifier_mp_kiwi_root:IsPurgable() return true end
function modifier_mp_kiwi_root:CheckState() return {[MODIFIER_STATE_ROOTED] = true} end

-- =====================================================================
-- Q: WET DASH (в форме быстрее/дальше, стаков вдвое больше; канал остаётся)
-- =====================================================================

local function DashParams(ability)
    local distance = SpecialOr(ability, "distance", 1000)
    local speed    = SpecialOr(ability, "speed", 1200)
    local stacks   = SpecialOr(ability, "stacks", 1)

    local bonus = FormSpecial(ability, "distance_bonus", 0)
    if bonus then distance = distance + bonus end
    local fs = FormSpecial(ability, "speed", 0)
    if fs then speed = fs end
    local mult = FormSpecial(ability, "stack_mult", 1)
    if mult then stacks = math.floor(stacks * mult) end

    return distance, speed, stacks
end

function mp_wet_dash:GetChannelTime()
    local distance, speed = DashParams(self)
    return distance / speed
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

    local distance, speed, stacks = DashParams(self)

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
-- W: GRAVITY POTION — кольцо капель 2 сек, потом стяжка
-- =====================================================================

local function GravityParams(ability)
    local delay       = SpecialOr(ability, "delay", 2)
    local radius      = SpecialOr(ability, "radius", 1100)
    local speed       = SpecialOr(ability, "pull_speed", 900)
    local finalRadius = SpecialOr(ability, "pull_final_radius", 130)
    local maxPull     = SpecialOr(ability, "pull_max_duration", 4)
    local bonusStacks = 0

    local rb = FormSpecial(ability, "radius_bonus", 0)
    if rb then radius = radius + rb end
    local fd = FormSpecial(ability, "delay", 0)
    if fd then delay = fd end
    local fsp = FormSpecial(ability, "pull_speed", 0)
    if fsp then speed = fsp end
    local bs = FormSpecial(ability, "bonus_stacks", 0)
    if bs then bonusStacks = math.floor(bs) end

    return delay, radius, speed, finalRadius, maxPull, bonusStacks
end

function mp_gravity_potion:OnSpellStart()
    local caster = self:GetCaster()
    local delay, radius, speed, finalRadius, maxPull, bonusStacks = GravityParams(self)

    EmitSoundOn("Hero_Alchemist.UnstableConcoction.Throw", caster)

    local zs = {}
    ZoneSwap(zs, caster, radius)

    local startTime = GameRules:GetGameTime()
    local ability   = self

    GameRules:GetGameModeEntity():SetContextThink(DoUniqueString("mp_gravity_potion"), function()
        if not caster or caster:IsNull() or not caster:IsAlive() then
            ZoneKill(zs)
            return nil
        end

        local now = GameRules:GetGameTime()
        ZoneTick(zs)

        if now - startTime < delay then
            if zs.zone and now - zs.zone.born >= MP_ZONE_REFRESH then
                ZoneSwap(zs, caster, radius)
            end
            return 0.03
        end

        ZoneKill(zs)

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
                bonus_stacks = bonusStacks,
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
function modifier_mp_gravity_pull:GetEffectName() return "particles/units/heroes/hero_enigma/enigma_malefice.vpcf" end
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
    self.bonus_stacks = tonumber(kv.bonus_stacks) or 0
    if self.speed <= 0 then self.speed = 900 end
    if self.final_radius <= 0 then self.final_radius = 130 end
    self.arrived = false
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
    self.bonus_stacks = tonumber(kv.bonus_stacks) or self.bonus_stacks
    if self.speed <= 0 then self.speed = 900 end
    if self.final_radius <= 0 then self.final_radius = 130 end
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
        self.arrived = true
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
        if self.arrived and self.bonus_stacks > 0 then
            AddStacks(self:GetCaster(), parent, self.bonus_stacks, self:GetAbility())
        end
    end
end

-- =====================================================================
-- D: SPIT (в форме меняется ТОЛЬКО радиус)
-- =====================================================================

function mp_spit:OnProjectileHit(target, location)
    if not IsServer() or not target or target:IsNull() or not IsEnemyHero(self:GetCaster(), target) then
        return true
    end
    local caster = self:GetCaster()
    local base = SpecialOr(self, "base_damage", 50)
    local per  = SpecialOr(self, "damage_per_stack", 35)
    local rad  = FormSpecial(self, "splash_radius", 0) or SpecialOr(self, "splash_radius", 200)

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
        iMoveSpeed = SpecialOr(self, "projectile_speed", 1200),
        bDodgeable = false,
        bVisibleToEnemies = true,
        bProvidesVision = false
    })
end

-- =====================================================================
-- R: ГЕНЕРАЛЬНАЯ УБОРКА (форма + таунт на входе)
-- =====================================================================

function mp_clean_form:OnSpellStart()
    local caster   = self:GetCaster()
    local duration = SpecialOr(self, "duration", 14)
    local taunt    = SpecialOr(self, "taunt_duration", 3)

    caster:AddNewModifier(caster, self, "modifier_mp_clean_form", {
        duration          = duration,
        movespeed         = SpecialOr(self, "bonus_movespeed", 20),
        scale             = SpecialOr(self, "model_scale", 25),
        status_resistance = SpecialOr(self, "bonus_status_resistance", 20),
    })

    EmitGlobalSound("Hero_Axe.BerserkersCall")

    for _, enemy in pairs(FindEnemyHeroes(caster, caster:GetAbsOrigin(), 25000, true)) do
        if enemy:IsRealHero() and enemy:IsAlive() and not enemy:IsInvulnerable() then
            enemy:AddNewModifier(caster, self, "modifier_mp_ragebait",
                {duration = taunt, caster_entindex = caster:entindex()})
        end
    end
    print("[form] active " .. duration .. "s, taunt " .. taunt .. "s")
end

modifier_mp_clean_form = class({})
function modifier_mp_clean_form:IsHidden() return false end
function modifier_mp_clean_form:IsPurgable() return false end
function modifier_mp_clean_form:IsBuff() return true end
function modifier_mp_clean_form:GetTextureName() return "alchemist_chemical_rage" end
function modifier_mp_clean_form:GetEffectName() return MP_FORM_EFFECT end
function modifier_mp_clean_form:GetEffectAttachType() return PATTACH_ABSORIGIN_FOLLOW end

function modifier_mp_clean_form:DeclareFunctions()
    return {
        MODIFIER_PROPERTY_MOVESPEED_BONUS_PERCENTAGE,
        MODIFIER_PROPERTY_MODEL_SCALE,
        MODIFIER_PROPERTY_STATUS_RESISTANCE_STACKING,
    }
end

function modifier_mp_clean_form:OnCreated(kv)
    self.ms    = tonumber(kv.movespeed) or 20
    self.scale = tonumber(kv.scale) or 25
    self.sr    = tonumber(kv.status_resistance) or 20
    if IsServer() then self:StartIntervalThink(1.0) end
end

function modifier_mp_clean_form:GetModifierMoveSpeedBonus_Percentage() return self.ms end
function modifier_mp_clean_form:GetModifierModelScale() return self.scale end
function modifier_mp_clean_form:GetModifierStatusResistanceStacking() return self.sr end

-- пока форма активна, Загрязнение на врагах не спадает
function modifier_mp_clean_form:OnIntervalThink()
    if not IsServer() then return end
    local caster = self:GetParent()
    if not caster or caster:IsNull() then return end
    local expire = GetInnateValue(caster, "stack_expire", 10)
    local left = self:GetRemainingTime()
    for _, enemy in pairs(FindEnemyHeroes(caster, caster:GetAbsOrigin(), 25000, true)) do
        local m = enemy:FindModifierByName("modifier_mp_stack_counter")
        if m then m:SetDuration(left + expire, true) end
    end
end

-- =====================================================================
-- ТАУНТ (используется формой) + старый Рейджбайт как запасной ульта
-- =====================================================================

function mp_ragebait:OnSpellStart()
    local caster = self:GetCaster()
    local duration = SpecialOr(self, "duration", 6)
    local reduction = SpecialOr(self, "damage_reduction", 30)

    caster:AddNewModifier(caster, self, "modifier_mp_ragebait_reduction",
        {duration = duration, reduction = reduction})

    EmitGlobalSound("Hero_Axe.BerserkersCall")

    for _, enemy in pairs(FindEnemyHeroes(caster, caster:GetAbsOrigin(), 25000, true)) do
        if enemy:IsRealHero() and enemy:IsAlive() and not enemy:IsInvulnerable() then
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
-- DEBUG (чат): -wtest — кольцо W на 4 секунды без каста
-- =====================================================================
if IsServer() then
    ListenToGameEvent("player_chat", function(event)
        if string.lower(event.text or "") ~= "-wtest" then return end

        local hero = PlayerResource:GetSelectedHeroEntity(event.playerid)
        if not hero or hero:IsNull() then return end
        local ability = hero:FindAbilityByName("mp_gravity_potion")
        local radius = ability and SpecialOr(ability, "radius", 1100) or 1100

        local zs = {}
        ZoneSwap(zs, hero, radius)
        local untilTime = GameRules:GetGameTime() + 4.0

        GameRules:GetGameModeEntity():SetContextThink(DoUniqueString("mp_wtest"), function()
            local now = GameRules:GetGameTime()
            ZoneTick(zs)
            if now > untilTime then
                ZoneKill(zs)
                return nil
            end
            if hero and not hero:IsNull() and zs.zone and now - zs.zone.born >= MP_ZONE_REFRESH then
                ZoneSwap(zs, hero, radius)
            end
            return 0.03
        end, 0.03)
    end, nil)
end