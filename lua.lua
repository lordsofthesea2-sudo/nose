local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local Workspace = game:GetService("Workspace")

local localPlayer = Players.LocalPlayer
local camera = Workspace.CurrentCamera

-- Configuración de asistencia de apuntado
local FOV_RADIUS = 140 -- píxeles desde el centro de la pantalla
local SMOOTHNESS = 0.12 -- base de suavizado (0 = sin asistencia, 1 = giro instantáneo)
local MAX_DISTANCE = 250 -- studs
local INCLUDE_NPCS = true
local ENEMIES_FOLDER = Workspace:FindFirstChild("Enemies")

-- Configuración de resaltado visual (ESP / visión)
local SHOW_HIGHLIGHTS = true
local SHOW_PLAYERS = true
local SHOW_NPCS = true
local ENEMY_COLOR = Color3.fromRGB(255, 70, 70)
local TEAMMATE_COLOR = Color3.fromRGB(70, 180, 255)
local NPC_COLOR = Color3.fromRGB(255, 190, 50)

-- RemoteEvent opcional para validar disparos en el servidor
local validateShotEvent = ReplicatedStorage:FindFirstChild("ValidateShot") :: RemoteEvent?

local highlights: { [Model]: Highlight } = {}
local currentTargetCharacter: Model? = nil

local function hasLineOfSight(targetPart: BasePart, character: Model): boolean
	local origin = camera.CFrame.Position
	local direction = targetPart.Position - origin

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { localPlayer.Character, character }

	local result = Workspace:Raycast(origin, direction, params)
	return result == nil
end

local function evaluateCharacter(
	character: Model?,
	screenCenter: Vector2,
	closestPart: BasePart?,
	closestModel: Model?,
	closestDist: number
): (BasePart?, Model?, number)
	if not character or character == localPlayer.Character then
		return closestPart, closestModel, closestDist
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local head = character:FindFirstChild("Head") :: BasePart?

	if not (humanoid and humanoid.Health > 0 and head) then
		return closestPart, closestModel, closestDist
	end

	local distance = (head.Position - camera.CFrame.Position).Magnitude
	if distance > MAX_DISTANCE then
		return closestPart, closestModel, closestDist
	end

	local screenPos, onScreen = camera:WorldToViewportPoint(head.Position)
	if not onScreen then
		return closestPart, closestModel, closestDist
	end

	local distToCenter = (Vector2.new(screenPos.X, screenPos.Y) - screenCenter).Magnitude
	if distToCenter <= closestDist and hasLineOfSight(head, character) then
		return head, character, distToCenter
	end

	return closestPart, closestModel, closestDist
end

local function getClosestTarget(): (BasePart?, Model?)
	local screenCenter = Vector2.new(camera.ViewportSize.X / 2, camera.ViewportSize.Y / 2)
	local closestPart: BasePart? = nil
	local closestModel: Model? = nil
	local closestDist = FOV_RADIUS

	for _, otherPlayer in ipairs(Players:GetPlayers()) do
		if otherPlayer == localPlayer then
			continue
		end

		if localPlayer.Team and otherPlayer.Team and localPlayer.Team == otherPlayer.Team then
			continue
		end

		closestPart, closestModel, closestDist =
			evaluateCharacter(otherPlayer.Character, screenCenter, closestPart, closestModel, closestDist)
	end

	if INCLUDE_NPCS and ENEMIES_FOLDER then
		for _, model in ipairs(ENEMIES_FOLDER:GetChildren()) do
			if model:IsA("Model") then
				closestPart, closestModel, closestDist =
					evaluateCharacter(model, screenCenter, closestPart, closestModel, closestDist)
			end
		end
	end

	return closestPart, closestModel
end

local function clearHighlight(character: Model)
	local hl = highlights[character]
	if hl then
		hl:Destroy()
		highlights[character] = nil
	end
end

local function applyHighlight(character: Model, color: Color3)
	if not character or character == localPlayer.Character then
		return
	end

	local humanoid = character:FindFirstChildOfClass("Humanoid")
	local root = character:FindFirstChild("HumanoidRootPart")
	if not (humanoid and humanoid.Health > 0 and root) then
		clearHighlight(character)
		return
	end

	local hl = highlights[character]
	if not hl or not hl.Parent then
		hl = Instance.new("Highlight")
		hl.Name = "PlayerVisionHighlight"
		hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		hl.FillTransparency = 0.75
		hl.OutlineTransparency = 0
		hl.OutlineColor = Color3.new(1, 1, 1)
		hl.Adornee = character
		hl.Parent = character
		highlights[character] = hl
	end

	hl.FillColor = color
end

local function refreshHighlights()
	if not SHOW_HIGHLIGHTS then
		for character in pairs(highlights) do
			clearHighlight(character)
		end
		return
	end

	if SHOW_PLAYERS then
		for _, otherPlayer in ipairs(Players:GetPlayers()) do
			if otherPlayer == localPlayer then
				continue
			end

			local char = otherPlayer.Character
			if char then
				local isTeammate = localPlayer.Team and otherPlayer.Team and localPlayer.Team == otherPlayer.Team
				applyHighlight(char, isTeammate and TEAMMATE_COLOR or ENEMY_COLOR)
			end
		end
	end

	if SHOW_NPCS and ENEMIES_FOLDER then
		for _, model in ipairs(ENEMIES_FOLDER:GetChildren()) do
			if model:IsA("Model") then
				applyHighlight(model, NPC_COLOR)
			end
		end
	end
end

-- Disparo validado por el servidor (clic izquierdo o gatillo derecho)
UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
	if gameProcessed then
		return
	end

	local isFireInput = input.UserInputType == Enum.UserInputType.MouseButton1
		or input.KeyCode == Enum.KeyCode.ButtonR2

	if isFireInput and validateShotEvent and currentTargetCharacter then
		validateShotEvent:FireServer(currentTargetCharacter)
	end
end)

Players.PlayerRemoving:Connect(function(plr: Player)
	if plr.Character then
		clearHighlight(plr.Character)
	end
end)

-- Bucle de cámara / asistencia
RunService.RenderStepped:Connect(function(dt: number)
	local targetPart, targetModel = getClosestTarget()
	currentTargetCharacter = targetModel

	local isAiming = UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
		or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL2)

	if not isAiming or not targetPart then
		return
	end

	local alpha = 1 - math.exp(-SMOOTHNESS * 60 * dt)
	local currentCFrame = camera.CFrame
	local desiredCFrame = CFrame.lookAt(currentCFrame.Position, targetPart.Position)
	camera.CFrame = currentCFrame:Lerp(desiredCFrame, math.clamp(alpha, 0, 1))
end)

-- Bucle de resaltado
task.spawn(function()
	while true do
		refreshHighlights()
		task.wait(0.25)
	end
end)
