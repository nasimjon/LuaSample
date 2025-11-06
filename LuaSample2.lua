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
	local bulletModel = BulletsFolder:FindFirstChild(gun.Name) 
		or BulletsFolder:FindFirstChild("Default") -- finds a bullet model matching gun name or defaults
	if not bulletModel then 
		return nil -- exits if no bullet model found
	end

	-- clone and configure bullet
	local bulletClone = bulletModel:Clone() -- clones the bullet model
	bulletClone.Transparency = 1 -- makes the bullet invisible
	bulletClone.CanCollide = false -- disables collision
	bulletClone.CanQuery = false -- disables spatial queries
	bulletClone.CanTouch = false -- disables touch events
	bulletClone.Anchored = true -- anchors bullet in place initially
	bulletClone.CFrame = CFrame.new(fireData.Origin, fireData.Origin + fireData.Direction) -- positions bullet at firing origin facing direction
	bulletClone.Parent = GunEffectsFolder -- parents bullet to GunEffectsFolder in workspace

	-- create bullet instance
	local self = setmetatable({
		Bullet = bulletClone, -- stores bullet part
		Owner = shooter, -- stores player who fired
		Origin = fireData.Origin, -- stores starting position
		Direction = fireData.Direction, -- stores travel direction
		FireTime = fireData.FireTime, -- stores time fired
		BulletId = fireData.BulletId, -- stores unique bullet ID
		LastPosition = fireData.Origin, -- stores last frame position
		Collided = false, -- collision flag
	}, Bullet) -- sets metatable for methods

	-- play firing sound
	local hrp = shooter.Character 
		and shooter.Character:FindFirstChild("HumanoidRootPart") -- finds humanoid root part
	if hrp then
		SoundPlayer.Play3D(SFX.Tools.Gun.Fire, hrp) -- plays gun fire sound at HRP
	end

	-- cleanup bullet after time
	Debris:AddItem(bulletClone, 5) -- schedules bullet to be removed after 5 seconds
	bulletClone.Destroying:Once(function()
		ThrownBullets[bulletClone] = nil -- removes bullet from table on destruction
	end)

	-- store bullet in table
	ThrownBullets[bulletClone] = self -- adds bullet instance to ThrownBullets table

	-- return bullet instance
	return self
end

-- updates bullet position and checks for collision every frame
function Bullet:Update()
	-- calculate new position
	local currentTime = workspace:GetServerTimeNow() -- gets current server time
	local elapsedTime = currentTime - self.FireTime -- calculates time since fired
	local travelDistance = BULLET_SPEED * elapsedTime -- calculates distance traveled
	local newPosition = self.Origin + self.Direction * travelDistance -- computes new bullet position
	local newCFrame = CFrame.lookAt(newPosition, newPosition + self.Direction) -- creates new CFrame facing travel direction

	-- move bullet
	self.Bullet:PivotTo(newCFrame) -- updates bullet position
	self:CheckCollision() -- checks for collision at new position
	self.LastPosition = newPosition -- updates last known position
end

-- checks if bullet collides with any object and handles effects
function Bullet:CheckCollision()
	-- prepare raycast parameters
	local lastPos = self.LastPosition -- starting point for raycast
	local currentPos = self.Bullet.Position -- end point for raycast

	local params = RaycastParams.new() -- creates new raycast params
	params.FilterType = Enum.RaycastFilterType.Exclude -- excludes specific instances
	params.FilterDescendantsInstances = { self.Bullet, self.Owner.Character :: any } -- excludes bullet and shooter
	params.IgnoreWater = true -- ignores water
	params.CollisionGroup = self.Owner.Character:GetAttribute("CollisionGroup") or "Bullet" -- sets collision group

	local ray = workspace:Raycast(lastPos, currentPos - lastPos, params) -- performs raycast
	if not ray then 
		return -- exits if no hit
	end 

	-- mark collided
	self.Collided = true -- sets collision flag

	if ray.Instance then
		-- play hit sound
		SoundPlayer.Play3D(SFX.Tools.Gun.Hit, ray.Position) -- plays hit sound at collision

		-- find enemy model
		local enemyModel = ray.Instance:FindFirstAncestorWhichIsA("Model") -- finds the model hit
		local enemy = enemyModel and Players:GetPlayerFromCharacter(enemyModel) -- gets player from model
		local isHeadshot = ray.Instance.Name == "Head" -- checks if head was hit

		-- handle client visual effects
		if IS_CLIENT then
			if enemy and enemy:GetAttribute("InMatch") then -- checks if enemy is in match
				if self.Owner == Players.LocalPlayer 
					and enemy ~= self.Owner then -- ensures shooter is local and not self
					task.spawn(function()
						local strikeData: GameTypes.BulletStrikeData = { -- prepares strike data
							BulletId = self.BulletId, -- sets bullet ID
							Position = ray.Position, -- sets hit position
							Target = enemy, -- sets target
							HitTime = workspace:GetServerTimeNow(), -- sets time
						}
						if isHeadshot then 
							self:DisplayHeadshotVFX(ray.Instance) 
						end
						-- shows headshot effect if head
						local success = Network.GunKill:InvokeServer(strikeData, isHeadshot) -- invokes server to handle kill
						
						if not 
							success then 
							warn("server rejected gun kill") 
						end -- warn if server rejects
					end)
				end
			else
				self:DisplayBulletImpact(ray) -- shows impact effect if not enemy
			end

			if not 
				isHeadshot then
				self:DisplayHitVFX(ray.Position) -- shows normal hit effect
			end
		end

		-- handle practice targets
		if enemyModel:GetAttribute("Target") then
			task.spawn(function()
				local strikeData: GameTypes.BulletStrikeData = { -- prepares target strike data
					BulletId = self.BulletId, -- bullet ID
					Position = ray.Position, -- hit position
					Target = enemyModel, -- target model
					HitTime = workspace:GetServerTimeNow(), -- hit time
				}
				local success, 
				result = Network.KillPracticeTargetGun:InvokeServer(strikeData) -- calls server
				if not success then 
					warn("server rejected gun kill:", result) 
				end -- warn if rejected
			end)
		end
	end

	-- remove bullet after collision
	self.Bullet:Destroy() -- destroys bullet part
	ThrownBullets[self.Bullet] = nil -- removes bullet from table
end

-- displays a hit effect at the given position
function Bullet:DisplayHitVFX(position: Vector3)
	-- skip if too far
	local playerDistance = EffectsHandler:GetDistanceFromPlayer(position) -- calculates distance from local player
	if self.Owner ~= Players.LocalPlayer 
		and playerDistance > 200 then 
		return 
	end -- skips effect if too far

	-- clone effect and emit
	local hitEffect = VFX.Tools.Knife.KnifeImpact:Clone() -- clones hit effect
	hitEffect.Position = position -- sets effect position
	hitEffect.Anchored = true -- anchors effect
	hitEffect.Parent = GunEffectsFolder -- parents effect

	EffectsHandler:EmitAllParticles(hitEffect, nil, 2) -- emits particles
	Debris:AddItem(hitEffect, 5) -- cleans up effect
end

-- displays a headshot effect on the hit part
function Bullet:DisplayHeadshotVFX(head: BasePart)
	-- skip if too far
	local playerDistance = EffectsHandler:GetDistanceFromPlayer(head.Position) -- calculates distance
	if self.Owner ~= Players.LocalPlayer 
		and playerDistance > 200 then 
		return 
	end -- skip if too far

	local hitEffect = VFX.Tools.Gun.Headshot:Clone() -- clones headshot effect
	hitEffect.Parent = head -- parents to head

	-- enable particle emitters
	task.spawn(function()
		for _, emitter in hitEffect:GetChildren() do
			if emitter:IsA("ParticleEmitter") then
				emitter.Enabled = true -- enable emitter
				emitter.ZOffset += 2 -- adjust Z offset
			end
		end
		task.wait(1) -- wait 1 second
		for _, emitter in hitEffect:GetChildren() do
			if emitter:IsA("ParticleEmitter") then 
				emitter.Enabled = false 
			end -- disable emitter
		end
	end)

	Debris:AddItem(hitEffect, 5) -- cleanup after 5 seconds
end

-- displays a bullet impact effect at the hit location
function Bullet:DisplayBulletImpact(ray: RaycastResult)
	local playerDistance = EffectsHandler:GetDistanceFromPlayer(ray.Position) -- calculate distance
	if self.Owner ~= Players.LocalPlayer and playerDistance > 200 then  -- skip if too far
		return 
	end

	-- clone impact effect
	local impactEffect = VFX.Tools.Gun.BulletImpact:Clone() -- clone impact
	impactEffect.CFrame = CFrame.new(ray.Position, ray.Position + ray.Normal) -- set position
	impactEffect.Parent = GunEffectsFolder -- parent to folder

	EffectsHandler:EmitAllParticles(impactEffect, nil, 2) -- emit particles
	Debris:AddItem(impactEffect, 5) -- cleanup after 5 seconds
end

-- removes the bullet from the game and cleans up 
function Bullet:Cleanup()
	ThrownBullets[self.Bullet] = nil -- remove from table
	self.Bullet:Destroy() -- destroy bullet part
end

-- update all bullets 
RunService.RenderStepped:Connect(function()
	for _, bullet in pairs(ThrownBullets) do -- iterate bullets
		if not bullet.Collided then
			bullet:Update() -- update position and check collision
		end
	end
end)

-- fire a new bullet
if IS_CLIENT then
	Network.FireGunClient.OnClientEvent:Connect(function(gun, shooter, fireData)
		Bullet.new(gun, shooter, fireData) -- create new bullet instance
	end)
end

return Bullet -- returns Bullet module
