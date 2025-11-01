--[[

- @acevibed
- 3/8/2025

]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local RunService = game:GetService("RunService")
local Players = game:GetService("Players")
local Debris = game:GetService("Debris")

local GameTypes = require(ReplicatedStorage.Modules.Game.GameTypes)
local InstanceUtils = require(ReplicatedStorage.Modules.Utils.Instance)
local SoundPlayer = require(ReplicatedStorage.Modules.Utils.SoundPlayer)
local EffectsHandler = require(ReplicatedStorage.Modules.Utils.Services.Effects)
local Network = require(ReplicatedStorage.Network)

local Assets = ReplicatedStorage.Assets
local Models = Assets.Models
local SFX = Assets.SFX
local VFX = Assets.VFX

local BulletsFolder = VFX.Tools.Gun.Bullets

local GunEffectsFolder = Instance.new("Folder")
GunEffectsFolder.Name = "GunEffects"
GunEffectsFolder.Parent = workspace

local IS_CLIENT = RunService:IsClient()
local BULLET_SPEED = 1200

local ThrownBullets: { [BasePart]: any } = {}

local Bullet = {}
Bullet.__index = Bullet

-- creates a new bullet instance and sets up its properties
function Bullet.new(gun: Tool, shooter: Player, fireData: GameTypes.GunFireData)
	-- get bullet model from assets
	local bulletModel = BulletsFolder:FindFirstChild(gun.Name) or BulletsFolder:FindFirstChild("Default")
	if not bulletModel then return nil end

	-- clone and configure bullet
	local bulletClone = bulletModel:Clone()
	bulletClone.Transparency = 1
	bulletClone.CanCollide = false
	bulletClone.CanQuery = false
	bulletClone.CanTouch = false
	bulletClone.Anchored = true
	bulletClone.CFrame = CFrame.new(fireData.Origin, fireData.Origin + fireData.Direction)
	bulletClone.Parent = GunEffectsFolder

	-- create bullet instance
	local self = setmetatable({
		Bullet = bulletClone,
		Owner = shooter,
		Origin = fireData.Origin,
		Direction = fireData.Direction,
		FireTime = fireData.FireTime,
		BulletId = fireData.BulletId,
		LastPosition = fireData.Origin,
		Collided = false,
	}, Bullet)

	-- play firing sound
	local hrp = shooter.Character and shooter.Character:FindFirstChild("HumanoidRootPart")
	if hrp then
		SoundPlayer.Play3D(SFX.Tools.Gun.Fire, hrp)
	end

	-- cleanup bullet after time
	Debris:AddItem(bulletClone, 5)
	bulletClone.Destroying:Once(function()
		ThrownBullets[bulletClone] = nil
	end)

	-- store bullet in table
	ThrownBullets[bulletClone] = self
	return self
end

-- updates bullet position and checks for collision every frame
function Bullet:Update()
	-- calculate new position
	local currentTime = workspace:GetServerTimeNow()
	local elapsedTime = currentTime - self.FireTime
	local travelDistance = BULLET_SPEED * elapsedTime
	local newPosition = self.Origin + self.Direction * travelDistance
	local newCFrame = CFrame.lookAt(newPosition, newPosition + self.Direction)

	-- move bullet
	self.Bullet:PivotTo(newCFrame)
	self:CheckCollision()
	self.LastPosition = newPosition
end

-- checks if bullet collides with any object and handles effects
function Bullet:CheckCollision()
	-- prepare raycast parameters
	local lastPos = self.LastPosition
	local currentPos = self.Bullet.Position

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { self.Bullet, self.Owner.Character :: any }
	params.IgnoreWater = true
	params.CollisionGroup = self.Owner.Character:GetAttribute("CollisionGroup") or "Bullet"

	local ray = workspace:Raycast(lastPos, currentPos - lastPos, params)
	if not ray then return end

	-- mark collided
	self.Collided = true

	if ray.Instance then
		-- play hit sound
		SoundPlayer.Play3D(SFX.Tools.Gun.Hit, ray.Position)

		-- find enemy model
		local enemyModel = ray.Instance:FindFirstAncestorWhichIsA("Model")
		local enemy = enemyModel and Players:GetPlayerFromCharacter(enemyModel)
		local isHeadshot = ray.Instance.Name == "Head"

		-- handle client visual effects
		if IS_CLIENT then
			if enemy and enemy:GetAttribute("InMatch") then
				if self.Owner == Players.LocalPlayer and enemy ~= self.Owner then
					task.spawn(function()
						local strikeData: GameTypes.BulletStrikeData = {
							BulletId = self.BulletId,
							Position = ray.Position,
							Target = enemy,
							HitTime = workspace:GetServerTimeNow(),
						}
						if isHeadshot then self:DisplayHeadshotVFX(ray.Instance) end
						local success = Network.GunKill:InvokeServer(strikeData, isHeadshot)
						if not success then warn("server rejected gun kill") end
					end)
				end
			else
				self:DisplayBulletImpact(ray)
			end

			if not isHeadshot then
				self:DisplayHitVFX(ray.Position)
			end
		end

		-- handle practice targets
		if enemyModel:GetAttribute("Target") then
			task.spawn(function()
				local strikeData: GameTypes.BulletStrikeData = {
					BulletId = self.BulletId,
					Position = ray.Position,
					Target = enemyModel,
					HitTime = workspace:GetServerTimeNow(),
				}
				local success, result = Network.KillPracticeTargetGun:InvokeServer(strikeData)
				if not success then warn("server rejected gun kill:", result) end
			end)
		end
	end

	-- remove bullet after collision
	self.Bullet:Destroy()
	ThrownBullets[self.Bullet] = nil
end

-- displays a hit effect at the given position
function Bullet:DisplayHitVFX(position: Vector3)
	-- skip if too far
	local playerDistance = EffectsHandler:GetDistanceFromPlayer(position)
	if self.Owner ~= Players.LocalPlayer and playerDistance > 200 then return end

	-- clone effect and emit
	local hitEffect = VFX.Tools.Knife.KnifeImpact:Clone()
	hitEffect.Position = position
	hitEffect.Anchored = true
	hitEffect.Parent = GunEffectsFolder

	EffectsHandler:EmitAllParticles(hitEffect, nil, 2)
	Debris:AddItem(hitEffect, 5)
end

-- displays a headshot effect on the hit part
function Bullet:DisplayHeadshotVFX(head: BasePart)
	-- skip if too far
	local playerDistance = EffectsHandler:GetDistanceFromPlayer(head.Position)
	if self.Owner ~= Players.LocalPlayer and playerDistance > 200 then return end

	local hitEffect = VFX.Tools.Gun.Headshot:Clone()
	hitEffect.Parent = head

	-- enable particle emitters
	task.spawn(function()
		for _, emitter in hitEffect:GetChildren() do
			if emitter:IsA("ParticleEmitter") then
				emitter.Enabled = true
				emitter.ZOffset += 2
			end
		end
		task.wait(1)
		for _, emitter in hitEffect:GetChildren() do
			if emitter:IsA("ParticleEmitter") then emitter.Enabled = false end
		end
	end)

	Debris:AddItem(hitEffect, 5)
end

-- displays a bullet impact effect at the hit location
function Bullet:DisplayBulletImpact(ray: RaycastResult)
	-- skip if too far
	local playerDistance = EffectsHandler:GetDistanceFromPlayer(ray.Position)
	if self.Owner ~= Players.LocalPlayer and playerDistance > 200 then return end

	-- clone impact effect
	local impactEffect = VFX.Tools.Gun.BulletImpact:Clone()
	impactEffect.CFrame = CFrame.new(ray.Position, ray.Position + ray.Normal)
	impactEffect.Parent = GunEffectsFolder

	EffectsHandler:EmitAllParticles(impactEffect, nil, 2)
	Debris:AddItem(impactEffect, 5)
end

-- removes the bullet from the game and cleans up 
function Bullet:Cleanup()
	ThrownBullets[self.Bullet] = nil
	self.Bullet:Destroy()
end

-- update all bullets 
RunService.RenderStepped:Connect(function()
	for _, bullet in pairs(ThrownBullets) do
		if not bullet.Collided then
			bullet:Update()
		end
	end
end)

-- fire a new bullet
if IS_CLIENT then
	Network.FireGunClient.OnClientEvent:Connect(function(gun, shooter, fireData)
		Bullet.new(gun, shooter, fireData)
	end)
end

return Bullet
