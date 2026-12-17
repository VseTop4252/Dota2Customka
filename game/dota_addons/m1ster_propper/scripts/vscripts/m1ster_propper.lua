-- M1ster_Propper custom hero. Mechanics are implemented in Lua for Dota 2 Workshop Tools.

LinkLuaModifier("modifier_mp_stack_counter", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_innate_aura", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_innate_aura_target", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_status_resistance", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_wet_dash", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_kiwi_trap", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_kiwi_root", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_ragebait", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)
LinkLuaModifier("modifier_mp_ragebait_reduction", "m1ster_propper", LUA_MODIFIER_MOTION_NONE)

mp_wet_dash = class({})
mp_gravity_potion = class({})
mp_fruit_attack = class({})
mp_spit = class({})
mp_ragebait = class({})
mp_slippery_type = class({})

local function IsEnemyHero(caster, unit)
    return unit and not unit:IsNull() and unit:IsHero() and unit:GetTeamNumber() ~= caster:GetTeamNumber()
end

local function FindEnemyHeroes(caster, point, radius, includeMagicImmune)
    local flags = DOTA_UNIT_TARGET_FLAG_NONE
    if includeMagicImmune then flags = flags + DOTA_UNIT_TARGET_FLAG_MAGIC_IMMUNE_ENEMIES end
    return FindUnitsInRadius(caster:GetTeamNumber(), point, nil, radius,
        DOTA_UNIT_TARGET_TEAM_ENEMY, DOTA_UNIT_TARGET_HERO, flags, FIND_ANY_ORDER, false)
end

local function AddStacks(caster, target, amount, ability)
    if not IsEnemyHero(caster, target) or amount <= 0 then return end
    local mod = target:FindModifierByName("modifier_mp_stack_counter")
    if not mod then
        mod = target:AddNewModifier(caster, ability, "modifier_mp_stack_counter", {duration = 15})
    else
        mod:SetDuration(15, true)
    end
    if mod then mod:SetStackCount(mod:GetStackCount() + amount) end
end

-- Shared unbounded stack counter. New stacks from any source refresh the common 15s expiry.
modifier_mp_stack_counter = class({})
function modifier_mp_stack_counter:IsDebuff() return true end
function modifier_mp_stack_counter:IsPurgable() return false end
function modifier_mp_stack_counter:RemoveOnDeath() return true end
function modifier_mp_stack_counter:DeclareFunctions() return {MODIFIER_PROPERTY_MOVESPEED_BONUS_PERCENTAGE} end
function modifier_mp_stack_counter:GetModifierMoveSpeedBonus_Percentage() return -math.min(80, self:GetStackCount()) end

-- Innate: aura stacks per second according to M1ster_Propper's current level.
modifier_mp_innate_aura = class({})
function modifier_mp_innate_aura:IsHidden() return true end
function modifier_mp_innate_aura:IsPurgable() return false end
function modifier_mp_innate_aura:IsAura() return true end
-- The innate also grants M1ster_Propper status resistance based on hero level.
function modifier_mp_innate_aura:DeclareFunctions() return {MODIFIER_PROPERTY_STATUS_RESISTANCE_STACKING} end
function modifier_mp_innate_aura:GetModifierStatusResistanceStacking()
    return math.min(50, self:GetParent():GetLevel() * 2)
end
function modifier_mp_innate_aura:GetAuraRadius() return 600 end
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
    if lvl >= 25 then stacks = 6 elseif lvl >= 20 then stacks = 5 elseif lvl >= 15 then stacks = 4 elseif lvl >= 10 then stacks = 3 elseif lvl >= 5 then stacks = 2 end
    AddStacks(caster, self:GetParent(), stacks, self:GetAbility())
end
function modifier_mp_innate_aura_target:OnIntervalThink() self:ApplyTick() end

modifier_mp_status_resistance = class({})
function modifier_mp_status_resistance:IsHidden() return true end
function modifier_mp_status_resistance:IsPurgable() return false end
function modifier_mp_status_resistance:DeclareFunctions() return {MODIFIER_PROPERTY_STATUS_RESISTANCE_STACKING} end
function modifier_mp_status_resistance:GetModifierStatusResistanceStacking() return math.min(50, self:GetParent():GetLevel() * 2) end

function mp_slippery_type:GetIntrinsicModifierName() return "modifier_mp_innate_aura" end

-- Projectile helpers: all thrown objects travel visibly instead of resolving at cast time.
function mp_fruit_attack:OnProjectileHit(target, location)
    if not IsServer() or not location then return true end
    local caster = self:GetCaster()
    if not caster or caster:IsNull() then return true end
    for _, enemy in pairs(FindEnemyHeroes(caster, location, 400, true)) do
        ApplyDamage({victim = enemy, attacker = caster, ability = self,
            damage = 100 + 50 * (self:GetLevel() - 1), damage_type = DAMAGE_TYPE_PURE})
        AddStacks(caster, enemy, self:GetLevel() + 1, self)
    end
    EmitSoundOnLocationWithCaster(location, "Hero_Techies.LandMine.Plant", caster)
    return true
end

function mp_spit:OnProjectileHit(target, location)
    if not IsServer() or not target or target:IsNull() or not IsEnemyHero(self:GetCaster(), target) then return true end
    local caster = self:GetCaster()
    for _, enemy in pairs(FindEnemyHeroes(caster, target:GetAbsOrigin(), 200, true)) do
        local mod = enemy:FindModifierByName("modifier_mp_stack_counter")
        local n = mod and mod:GetStackCount() or 0
        ApplyDamage({victim=enemy, attacker=caster, ability=self, damage=50+35*n, damage_type=DAMAGE_TYPE_MAGICAL})
        if mod then mod:Destroy() end
    end
    return true
end

-- Q: 900 range, 1200 units/sec. Channel cancellation stops travel immediately.
function mp_wet_dash:GetChannelTime() return 0.75 end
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
    local step = math.min(1200 * dt, 900 - self.mp_travelled)
    if step <= 0 then caster:InterruptChannel(); return end
    local nextPos = caster:GetAbsOrigin() + self.mp_direction * step
    nextPos.z = GetGroundHeight(nextPos, caster)
    -- SetAbsOrigin intentionally crosses trees, cliffs and structures; final clear-space correction is done on finish.
    caster:SetAbsOrigin(nextPos)
    local touched = FindUnitsInLine(caster:GetTeamNumber(), self.mp_last, nextPos, nil, 100,
        DOTA_UNIT_TARGET_TEAM_ENEMY, DOTA_UNIT_TARGET_HERO, DOTA_UNIT_TARGET_FLAG_NONE)
    for _, enemy in pairs(touched) do
        local idx = enemy:entindex()
        if not self.mp_hit[idx] then
            self.mp_hit[idx] = true
            AddStacks(caster, enemy, self:GetLevel(), self)
        end
    end
    self.mp_last = nextPos
    self.mp_travelled = self.mp_travelled + step
    if self.mp_travelled >= 900 then caster:InterruptChannel() end
end
function mp_wet_dash:OnChannelFinish(interrupted)
    local caster = self:GetCaster()
    if caster and not caster:IsNull() then FindClearSpaceForUnit(caster, caster:GetAbsOrigin(), true) end
end

-- W: two-second preparation, then instant pull of enemy heroes (not BKB / invulnerable).
function mp_gravity_potion:OnSpellStart()
    local caster = self:GetCaster()
    local origin = caster:GetAbsOrigin()
    local ability = self
    EmitSoundOn("Hero_Alchemist.UnstableConcoction.Throw", caster)
    GameRules:GetGameModeEntity():SetContextThink(DoUniqueString("mp_gravity_potion"), function()
        if not caster or caster:IsNull() or not caster:IsAlive() then return end
        local enemies = FindEnemyHeroes(caster, origin, 1200, true)
        local center = caster:GetAbsOrigin()
        local placed = {}
        local count = 0
        for _, enemy in pairs(enemies) do
            if not enemy:IsNull() and enemy:IsAlive() and not enemy:IsInvulnerable() and not enemy:IsMagicImmune() then
                count = count + 1
                -- Spread units around the caster, never on top of his model or each other.
                local angle = (count - 1) * (2 * math.pi / math.max(1, #enemies))
                local radius = 150 + (count % 2) * 35
                local candidate = center + Vector(math.cos(angle) * radius, math.sin(angle) * radius, 0)
                candidate.z = GetGroundHeight(candidate, enemy)
                FindClearSpaceForUnit(enemy, candidate, true)
                for _, otherPos in pairs(placed) do
                    if (enemy:GetAbsOrigin() - otherPos):Length2D() < 90 then
                        local nudge = center + Vector(math.cos(angle + 0.6) * 230, math.sin(angle + 0.6) * 230, 0)
                        nudge.z = GetGroundHeight(nudge, enemy)
                        FindClearSpaceForUnit(enemy, nudge, true)
                    end
                end
                table.insert(placed, enemy:GetAbsOrigin())
            end
        end
        return nil
    end, 2.0)
end

-- E: autocast toggles kiwi scatter mode; normal cast throws the orange.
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
    local distance = math.min(delta:Length2D(), 1000)
    local direction = delta:Normalized()
    if direction:Length2D() < 0.01 then direction = caster:GetForwardVector() end
    ProjectileManager:CreateLinearProjectile({
        Ability = self, EffectName = "particles/items_fx/enchanted_mango.vpcf",
        vSpawnOrigin = origin + Vector(0,0,60), vVelocity = direction * 1200,
        fDistance = distance, fStartRadius = 24, fEndRadius = 24,
        iUnitTargetTeam = DOTA_UNIT_TARGET_TEAM_NONE,
        iUnitTargetType = DOTA_UNIT_TARGET_NONE, iUnitTargetFlags = DOTA_UNIT_TARGET_FLAG_NONE,
        bDeleteOnHit = false, bProvidesVision = false
    })
end
function mp_fruit_attack:OnChannelThink(dt)
    self.mp_scatter_elapsed = self.mp_scatter_elapsed + dt
    local desired = math.min(20, math.floor(self.mp_scatter_elapsed * 20) + 1)
    while self.mp_scatter_count < desired do
        self.mp_scatter_count = self.mp_scatter_count + 1
        local angle = RandomFloat(0, 2 * math.pi)
        local radius = 500 * math.sqrt(RandomFloat(0, 1))
        local pos = self.mp_origin + Vector(math.cos(angle) * radius, math.sin(angle) * radius, 0)
        local thinker = CreateModifierThinker(self:GetCaster(), self, "modifier_mp_kiwi_trap", {duration = 10}, pos, self:GetCaster():GetTeamNumber(), false)
        if thinker then
            local p = ParticleManager:CreateParticle("particles/items_fx/enchanted_mango.vpcf", PATTACH_ABSORIGIN, thinker)
            ParticleManager:SetParticleControl(p, 0, pos + Vector(0,0,8))
            thinker.mp_kiwi_particle = p
        end
    end
end
function mp_fruit_attack:OnChannelFinish(interrupted)
    -- Already scattered kiwis intentionally remain on the ground if the cast is interrupted.
end

modifier_mp_kiwi_trap = class({})
function modifier_mp_kiwi_trap:IsHidden() return false end
function modifier_mp_kiwi_trap:IsPurgable() return false end
function modifier_mp_kiwi_trap:OnCreated()
    if IsServer() then self:StartIntervalThink(0.03) end
end
function modifier_mp_kiwi_trap:OnIntervalThink()
    local thinker = self:GetParent()
    local caster = self:GetCaster()
    if not caster or caster:IsNull() then self:Destroy(); return end
    local units = FindUnitsInRadius(caster:GetTeamNumber(), thinker:GetAbsOrigin(), nil, 50,
        DOTA_UNIT_TARGET_TEAM_ENEMY, DOTA_UNIT_TARGET_HERO + DOTA_UNIT_TARGET_BASIC,
        DOTA_UNIT_TARGET_FLAG_NONE, FIND_ANY_ORDER, false)
    for _, enemy in pairs(units) do
        if not enemy:IsMagicImmune() and not enemy:IsInvulnerable() then
            ApplyDamage({victim=enemy, attacker=caster, ability=self:GetAbility(), damage=40 + 20 * (self:GetAbility():GetLevel()-1), damage_type=DAMAGE_TYPE_MAGICAL})
            AddStacks(caster, enemy, 1, self:GetAbility())
            enemy:AddNewModifier(caster, self:GetAbility(), "modifier_mp_kiwi_root", {duration=0.5})
            self:Destroy()
            return
        end
    end
end
modifier_mp_kiwi_root = class({})
function modifier_mp_kiwi_root:IsDebuff() return true end
function modifier_mp_kiwi_root:IsPurgable() return true end
function modifier_mp_kiwi_root:CheckState() return {[MODIFIER_STATE_ROOTED] = true} end

function modifier_mp_kiwi_trap:OnDestroy()
    if not IsServer() then return end
    local thinker = self:GetParent()
    if thinker and not thinker:IsNull() then UTIL_Remove(thinker) end
end

-- D: removes each affected hero's own stack count and deals 50 + 35*N magical damage.
function mp_spit:OnSpellStart()
    local caster = self:GetCaster()
    local target = self:GetCursorTarget()
    if not target or target:IsNull() or not IsEnemyHero(caster, target) then return end
    ProjectileManager:CreateTrackingProjectile({
        Target = target, Source = caster, Ability = self,
        EffectName = "particles/units/heroes/hero_bristleback/bristleback_viscous_nasal_goo.vpcf",
        iMoveSpeed = 1200, bDodgeable = false, bVisibleToEnemies = true,
        bProvidesVision = false
    })
end

-- R: global hard taunt. Targets are captured once at cast completion; respawns are never re-added.
function mp_ragebait:OnSpellStart()
    local caster = self:GetCaster()
    local duration = ({6,8,10})[self:GetLevel()] or 6
    local reduction = ({30,40,50})[self:GetLevel()] or 30
    caster:AddNewModifier(caster, self, "modifier_mp_ragebait_reduction", {duration=duration, reduction=reduction})
    EmitGlobalSound("Hero_Axe.BerserkersCall")
    local enemies = FindEnemyHeroes(caster, caster:GetAbsOrigin(), 25000, true)
    for _, enemy in pairs(enemies) do
        if not enemy:IsNull() and enemy:IsRealHero() and enemy:IsAlive() and not enemy:IsInvulnerable() then
            enemy:AddNewModifier(caster, self, "modifier_mp_ragebait", {duration=duration, caster_entindex=caster:entindex()})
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
        [MODIFIER_STATE_TAUNTED] = true,
        [MODIFIER_STATE_SILENCED] = true,
        [MODIFIER_STATE_MUTED] = true,
        [MODIFIER_STATE_STUNNED] = false,
        [MODIFIER_STATE_ROOTED] = false,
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
    ExecuteOrderFromTable({UnitIndex=parent:entindex(), OrderType=DOTA_UNIT_ORDER_ATTACK_TARGET, TargetIndex=caster:entindex(), Queue=false})
end
