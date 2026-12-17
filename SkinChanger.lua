--[[
	SKIN CHANGER - CORRIGIDO
	Correções principais:
	- Não altera o tamanho original das partes R15 ao aplicar meshes.
	- Impede renderizações simultâneas.
	- Evita reaplicações duplicadas no respawn.
	- Restaura meshes, cores, juntas e acessórios antes de renderizar.
	- Impede que uma operação antiga altere um personagem novo.
]]

local Players = game:GetService("Players")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local MarketplaceService = game:GetService("MarketplaceService")
local AssetService = game:GetService("AssetService")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local ENV = (getgenv and getgenv()) or _G

if ENV.SkinChangerUnload then
	pcall(ENV.SkinChangerUnload)
end

local CONFIG_FILE = "skinchanger_config.json"
local Config = {
	accent = 1,
	scale = 1,
	animations = true,
	notifications = true,
	keepOnRespawn = true,
	restoreOnClose = true,
	toggleKey = "RightShift",
}

local function loadConfig()
	pcall(function()
		if isfile and isfile(CONFIG_FILE) then
			local data = HttpService:JSONDecode(readfile(CONFIG_FILE))
			for key, value in pairs(data) do
				if type(value) == type(Config[key]) then
					Config[key] = value
				end
			end
		end
	end)
end

local function saveConfig()
	pcall(function()
		if writefile then
			writefile(CONFIG_FILE, HttpService:JSONEncode(Config))
		end
	end)
end

loadConfig()

local TYPE_NAMES = {
	[2] = "Camiseta (T-Shirt)", [8] = "Chapéu", [11] = "Camisa",
	[12] = "Calça", [17] = "Cabeça", [18] = "Rosto",
	[27] = "Torso", [28] = "Braço direito", [29] = "Braço esquerdo",
	[30] = "Perna esquerda", [31] = "Perna direita",
	[41] = "Cabelo", [42] = "Acessório de rosto", [43] = "Pescoço",
	[44] = "Ombro", [45] = "Frente", [46] = "Costas", [47] = "Cintura",
	[64] = "Camiseta 3D", [65] = "Camisa 3D", [66] = "Calça 3D",
	[67] = "Jaqueta", [68] = "Suéter", [69] = "Shorts",
	[70] = "Sapato esquerdo", [71] = "Sapato direito",
	[72] = "Vestido / Saia", [76] = "Sobrancelha",
	[77] = "Cílios", [79] = "Cabeça dinâmica",
}

local ACCESSORY = {}
for _, id in ipairs({8, 41, 42, 43, 44, 45, 46, 47, 64, 65, 66, 67, 68, 69, 70, 71, 72, 76, 77}) do
	ACCESSORY[id] = true
end

local BODY = {
	[17] = true, [27] = true, [28] = true,
	[29] = true, [30] = true, [31] = true, [79] = true,
}

local CLOTHING = {
	[2] = "ShirtGraphic",
	[11] = "Shirt",
	[12] = "Pants",
}

local function priority(typeId)
	if BODY[typeId] then return 1 end
	if typeId == 18 then return 2 end
	if CLOTHING[typeId] then return 3 end
	return 4
end

local function slotOf(typeId)
	if typeId == 79 then return 17 end
	if ACCESSORY[typeId] then return nil end
	return typeId
end

local Catalog = {
	info = {},
	objects = {},
}

local function retry(fn)
	local result
	for attempt = 1, 3 do
		local ok, value = pcall(fn)
		if ok then return true, value end
		result = value
		task.wait(0.4 * attempt)
	end
	return false, tostring(result)
end

function Catalog.getInfo(id)
	if Catalog.info[id] then
		return Catalog.info[id]
	end

	local ok, data = retry(function()
		return MarketplaceService:GetProductInfo(id, Enum.InfoType.Asset)
	end)

	if not ok or not data then
		return nil, "ID " .. id .. " não encontrado"
	end

	local info = {
		id = id,
		name = data.Name or ("Item " .. id),
		typeId = data.AssetTypeId,
		creator = (data.Creator and data.Creator.Name) or "?",
		price = data.PriceInRobux,
		description = data.Description or "",
	}

	info.typeName = TYPE_NAMES[info.typeId] or ("Tipo " .. tostring(info.typeId))
	info.compatible = TYPE_NAMES[info.typeId] ~= nil

	Catalog.info[id] = info
	return info
end

function Catalog.getObjects(id)
	if Catalog.objects[id] then
		return Catalog.objects[id]
	end

	local ok, result = retry(function()
		local objects = game:GetObjects("rbxassetid://" .. id)
		assert(objects and #objects > 0, "asset vazio")
		return objects
	end)

	if not ok then
		return nil, result
	end

	Catalog.objects[id] = result
	return result
end

local function findAll(objects, className)
	local found = {}

	for _, root in ipairs(objects) do
		if root:IsA(className) then
			table.insert(found, root)
		end

		for _, descendant in ipairs(root:GetDescendants()) do
			if descendant:IsA(className) then
				table.insert(found, descendant)
			end
		end
	end

	return found
end

function Catalog.getUser(userId)
	local ok, appearance = retry(function()
		return Players:GetCharacterAppearanceInfoAsync(userId)
	end)

	if not ok or not appearance then
		return nil, "Não foi possível carregar o usuário " .. userId
	end

	local okName, name = retry(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)

	local user = {
		id = userId,
		name = okName and name or ("User " .. userId),
		assets = {},
		colors = {},
	}

	for _, asset in ipairs(appearance.assets or {}) do
		local typeId = asset.assetType and asset.assetType.id

		if TYPE_NAMES[typeId] then
			table.insert(user.assets, {
				id = asset.id,
				typeId = typeId,
				name = asset.name,
				typeName = TYPE_NAMES[typeId],
			})
		end
	end

	local hex = appearance.bodyColor3s
	local brick = appearance.bodyColors

	for _, key in ipairs({"head", "torso", "leftArm", "rightArm", "leftLeg", "rightLeg"}) do
		pcall(function()
			if hex and hex[key .. "Color3"] then
				user.colors[key] = Color3.fromHex(hex[key .. "Color3"])
			elseif brick and brick[key .. "ColorId"] then
				user.colors[key] = BrickColor.new(brick[key .. "ColorId"]).Color
			end
		end)
	end

	return user
end

----------------------------------------------------------------
-- MOTOR DE SKIN
----------------------------------------------------------------

local Skin = {
	state = {base = nil, items = {}},
	history = {},
	snap = nil,
	rendering = false,
	characterGeneration = 0,
}

local COLOR_GROUP = {
	Head = "head",
	Torso = "torso",
	UpperTorso = "torso",
	LowerTorso = "torso",
	["Left Arm"] = "leftArm",
	LeftUpperArm = "leftArm",
	LeftLowerArm = "leftArm",
	LeftHand = "leftArm",
	["Right Arm"] = "rightArm",
	RightUpperArm = "rightArm",
	RightLowerArm = "rightArm",
	RightHand = "rightArm",
	["Left Leg"] = "leftLeg",
	LeftUpperLeg = "leftLeg",
	LeftLowerLeg = "leftLeg",
	LeftFoot = "leftLeg",
	["Right Leg"] = "rightLeg",
	RightUpperLeg = "rightLeg",
	RightLowerLeg = "rightLeg",
	RightFoot = "rightLeg",
}

local function legLength(char)
	local ok, length = pcall(function()
		local function y(part, attachment)
			return char[part][attachment].Position.Y
		end

		return -(
			y("HumanoidRootPart", "RootRigAttachment")
			- y("LowerTorso", "RootRigAttachment")
			+ y("LowerTorso", "RightHipRigAttachment")
			- y("RightUpperLeg", "RightHipRigAttachment")
			+ y("RightUpperLeg", "RightKneeRigAttachment")
			- y("RightLowerLeg", "RightKneeRigAttachment")
			+ y("RightLowerLeg", "RightAnkleRigAttachment")
			- y("RightFoot", "RightAnkleRigAttachment")
			- char.RightFoot.Size.Y / 2
		)
	end)

	return ok and length or nil
end

function Skin.takeSnapshot(char)
	local hum = char:FindFirstChildOfClass("Humanoid") or char:WaitForChild("Humanoid", 10)
	if not hum then
		return false
	end

	local snap = {
		char = char,
		hum = hum,
		parts = {},
		motors = {},
		added = {},
		stashed = {},
		hipHeight = hum.HipHeight,
		legLength = legLength(char),
	}

	for _, part in ipairs(char:GetChildren()) do
		if part:IsA("BasePart") and COLOR_GROUP[part.Name] then
			local data = {
				color = part.Color,
				attachments = {},
				size = part.Size,
				transparency = part.Transparency,
				localTransparencyModifier = part.LocalTransparencyModifier,
			}

			if part:IsA("MeshPart") then
				part.Archivable = true
				data.template = part:Clone()
				data.texture = part.TextureID
			end

			for _, attachment in ipairs(part:GetChildren()) do
				if attachment:IsA("Attachment") then
					data.attachments[attachment] = attachment.CFrame
				end
			end

			snap.parts[part] = data
		end
	end

	for _, descendant in ipairs(char:GetDescendants()) do
		if descendant:IsA("Motor6D") then
			snap.motors[descendant] = {
				descendant.C0,
				descendant.C1,
			}
		end
	end

	Skin.snap = snap
	return true
end

local function stash(inst)
	local snap = Skin.snap
	if not snap or not inst or not inst.Parent then
		return
	end

	if snap.added[inst] then
		snap.added[inst] = nil
		inst:Destroy()
		return
	end

	for _, entry in ipairs(snap.stashed) do
		if entry[1] == inst then
			return
		end
	end

	table.insert(snap.stashed, {inst, inst.Parent})
	inst.Parent = nil
end

local function add(inst, parent)
	local snap = Skin.snap
	assert(snap, "snapshot não encontrado")

	snap.added[inst] = true
	inst.Parent = parent
	return inst
end

local function clearChildren(parent, className, filter)
	for _, child in ipairs(parent:GetChildren()) do
		if child:IsA(className) and (not filter or filter(child)) then
			stash(child)
		end
	end
end

function Skin.restore()
	local snap = Skin.snap
	if not snap or not snap.char or not snap.char.Parent then
		return
	end

	for inst in pairs(snap.added) do
		if inst and inst.Parent then
			inst:Destroy()
		end
	end

	snap.added = {}

	for index = #snap.stashed, 1, -1 do
		local entry = snap.stashed[index]
		local inst, originalParent = entry[1], entry[2]

		if inst and originalParent and originalParent.Parent then
			pcall(function()
				inst.Parent = originalParent
			end)
		end
	end

	snap.stashed = {}

	for part, data in pairs(snap.parts) do
		if part and part.Parent then
			pcall(function()
				if data.template and part:IsA("MeshPart") then
					part:ApplyMesh(data.template)
					part.TextureID = data.texture
				end

				part.Size = data.size
				part.Color = data.color
				part.Transparency = data.transparency
				part.LocalTransparencyModifier = data.localTransparencyModifier

				for attachment, cf in pairs(data.attachments) do
					if attachment and attachment.Parent == part then
						attachment.CFrame = cf
					end
				end
			end)
		end
	end

	for motor, values in pairs(snap.motors) do
		if motor and motor.Parent then
			pcall(function()
				motor.C0 = values[1]
				motor.C1 = values[2]
			end)
		end
	end

	if snap.hum and snap.hum.Parent then
		snap.hum.HipHeight = snap.hipHeight
	end
end

local function refreshJoints()
	local snap = Skin.snap
	if not snap then
		return
	end

	for motor in pairs(snap.motors) do
		pcall(function()
			if motor and motor.Parent and motor.Part0 and motor.Part1 then
				local attachmentName = motor.Name .. "RigAttachment"
				local a0 = motor.Part0:FindFirstChild(attachmentName)
				local a1 = motor.Part1:FindFirstChild(attachmentName)

				if a0 and a1 then
					motor.C0 = a0.CFrame
					motor.C1 = a1.CFrame
				end
			end
		end)
	end

	local length = legLength(snap.char)
	if length and snap.legLength and snap.hum then
		snap.hum.HipHeight = math.max(0, snap.hipHeight + length - snap.legLength)
	end
end

----------------------------------------------------------------
-- APLICAÇÃO DE MESH CORRIGIDA
----------------------------------------------------------------

local function applyMeshPart(target, source)
	assert(target and target:IsA("MeshPart"), "parte de destino inválida")
	assert(source and source:IsA("MeshPart"), "mesh de origem inválida")

	local originalSize = target.Size

	target:ApplyMesh(source)

	-- Não copiar Size da mesh do catálogo.
	-- Isso era capaz de transformar o torso em um bloco enorme.
	target.Size = originalSize
	target.TextureID = source.TextureID

	clearChildren(target, "SurfaceAppearance")
	clearChildren(target, "FaceControls")

	for _, child in ipairs(source:GetChildren()) do
		if child:IsA("SurfaceAppearance") or child:IsA("FaceControls") then
			add(child:Clone(), target)
		elseif child:IsA("Attachment") then
			local existing = target:FindFirstChild(child.Name)
			if existing and existing:IsA("Attachment") then
				existing.CFrame = child.CFrame
			end
		end
	end

	if target.Name == "Head" and source:FindFirstChildOfClass("FaceControls") then
		clearChildren(target, "Decal")
	end

	local data = Skin.snap.parts[target]
	if data then
		data.modified = true
	end
end

local BODY_TARGETS = {
	[17] = {Head = true},
	[27] = {Torso = true, UpperTorso = true, LowerTorso = true},
	[28] = {["Right Arm"] = true, RightUpperArm = true, RightLowerArm = true, RightHand = true},
	[29] = {["Left Arm"] = true, LeftUpperArm = true, LeftLowerArm = true, LeftHand = true},
	[30] = {["Left Leg"] = true, LeftUpperLeg = true, LeftLowerLeg = true, LeftFoot = true},
	[31] = {["Right Leg"] = true, RightUpperLeg = true, RightLowerLeg = true, RightFoot = true},
	[79] = {Head = true},
}

local function applyBody(typeId, objects)
	local snap = Skin.snap
	local char = snap.char
	local applied = false
	local allowedTargets = BODY_TARGETS[typeId] or {}

	if snap.hum.RigType == Enum.HumanoidRigType.R15 then
		local chosen = {}
		local scores = {}

		for _, mesh in ipairs(findAll(objects, "MeshPart")) do
			if allowedTargets[mesh.Name] then
				local folder = mesh.Parent and mesh.Parent.Name or ""
				local score = (folder == "R15Fixed" and 3)
					or (folder == "R15ArtistIntent" and 2)
					or 1

				if score > (scores[mesh.Name] or 0) then
					chosen[mesh.Name] = mesh
					scores[mesh.Name] = score
				end
			end
		end

		for name, mesh in pairs(chosen) do
			local target = char:FindFirstChild(name)

			if target and target:IsA("MeshPart") and snap.parts[target] then
				applyMeshPart(target, mesh)
				applied = true
			end
		end

		-- Fallback para cabeça clássica.
		if not applied and (typeId == 17 or typeId == 79) then
			local special = findAll(objects, "SpecialMesh")[1]
			local head = char:FindFirstChild("Head")

			if special and head and head:IsA("MeshPart") then
				local ok, mesh = pcall(function()
					return AssetService:CreateMeshPartAsync(special.MeshId)
				end)

				if ok and mesh then
					local originalSize = head.Size
					mesh.Size = originalSize
					mesh.TextureID = special.TextureId
					applyMeshPart(head, mesh)
					mesh:Destroy()
					applied = true
				end
			end
		end

		if applied then
			refreshJoints()
		end
	else
		for _, characterMesh in ipairs(findAll(objects, "CharacterMesh")) do
			clearChildren(char, "CharacterMesh", function(existing)
				return existing.BodyPart == characterMesh.BodyPart
			end)

			add(characterMesh:Clone(), char)
			applied = true
		end

		if typeId == 17 or typeId == 79 then
			local special = findAll(objects, "SpecialMesh")[1]
			local head = char:FindFirstChild("Head")

			if special and head then
				clearChildren(head, "SpecialMesh")
				add(special:Clone(), head)
				applied = true
			end
		end
	end

	assert(applied, "nenhuma parte corporal compatível encontrada para " .. tostring(typeId))
end

----------------------------------------------------------------
-- ACESSÓRIOS E ROUPAS
----------------------------------------------------------------

local function attachAccessory(source)
	local char = Skin.snap.char
	local accessory = source:Clone()
	local handle = accessory:FindFirstChild("Handle")

	assert(handle, "acessório sem Handle")

	for _, descendant in ipairs(accessory:GetDescendants()) do
		if descendant:IsA("LuaSourceContainer") then
			descendant:Destroy()
		elseif descendant:IsA("BasePart") then
			descendant.Anchored = false
			descendant.CanCollide = false
			descendant.Massless = true
		end
	end

	local handleAttachment = handle:FindFirstChildOfClass("Attachment")
	local bodyPart, bodyAttachment

	if handleAttachment then
		for _, part in ipairs(char:GetChildren()) do
			if part:IsA("BasePart") then
				local found = part:FindFirstChild(handleAttachment.Name)

				if found and found:IsA("Attachment") then
					bodyPart = part
					bodyAttachment = found
					break
				end
			end
		end
	end

	bodyPart = bodyPart or char:FindFirstChild("Head")
	assert(bodyPart, "parte do corpo não encontrada")

	local c0 = bodyAttachment and bodyAttachment.CFrame or CFrame.new(0, 0.5, 0)
	local c1 = bodyAttachment and handleAttachment.CFrame or accessory.AttachmentPoint

	handle.CFrame = bodyPart.CFrame * c0 * c1:Inverse()

	add(accessory, char)

	local oldWeld = handle:FindFirstChild("AccessoryWeld")
	if oldWeld then
		oldWeld:Destroy()
	end

	local weld = Instance.new("Weld")
	weld.Name = "AccessoryWeld"
	weld.Part0 = handle
	weld.Part1 = bodyPart
	weld.C0 = c1
	weld.C1 = c0
	weld.Parent = handle
end

local function applyAsset(typeId, objects)
	local char = Skin.snap.char

	if ACCESSORY[typeId] then
		local accessories = findAll(objects, "Accessory")
		assert(#accessories > 0, "nenhum acessório no asset")

		for _, accessory in ipairs(accessories) do
			attachAccessory(accessory)
		end

	elseif CLOTHING[typeId] then
		local className = CLOTHING[typeId]
		local item = findAll(objects, className)[1]

		assert(item, "roupa não encontrada no asset")

		clearChildren(char, className)
		add(item:Clone(), char)

	elseif typeId == 18 then
		local decal = findAll(objects, "Decal")[1]
		local head = char:FindFirstChild("Head")

		assert(decal and head, "rosto não encontrado")

		clearChildren(head, "Decal")
		clearChildren(head, "FaceControls")
		clearChildren(head, "SurfaceAppearance")

		if head:IsA("MeshPart") then
			head.TextureID = ""
		end

		local copy = decal:Clone()
		copy.Name = "face"
		add(copy, head)

	elseif BODY[typeId] then
		applyBody(typeId, objects)
	end
end

local function applyColors(colors)
	if not colors then
		return
	end

	for part in pairs(Skin.snap.parts) do
		local color = colors[COLOR_GROUP[part.Name]]
		if color then
			part.Color = color
		end
	end

	local bodyColors = Instance.new("BodyColors")
	local map = {
		head = "HeadColor3",
		torso = "TorsoColor3",
		leftArm = "LeftArmColor3",
		rightArm = "RightArmColor3",
		leftLeg = "LeftLegColor3",
		rightLeg = "RightLegColor3",
	}

	for key, property in pairs(map) do
		if colors[key] then
			bodyColors[property] = colors[key]
		end
	end

	clearChildren(Skin.snap.char, "BodyColors")
	add(bodyColors, Skin.snap.char)
end

----------------------------------------------------------------
-- RENDERIZAÇÃO COM BLOQUEIO CONTRA DUPLICAÇÃO
----------------------------------------------------------------

function Skin.render()
	if Skin.rendering then
		error("Já existe uma aplicação de skin em andamento")
	end

	Skin.rendering = true

	local success, result, failed = xpcall(function()
		local char = LocalPlayer.Character
		assert(char, "personagem não encontrado")

		if not Skin.snap or Skin.snap.char ~= char then
			assert(Skin.takeSnapshot(char), "não foi possível criar snapshot")
		end

		assert(Skin.snap and Skin.snap.char == char, "snapshot inválido")

		local state = Skin.state
		local failures = {}
		local failedAssets = {}
		local overridden = {}
		local list = {}
		local seen = {}

		for _, item in ipairs(state.items) do
			local slot = slotOf(item.typeId)

			if slot then
				overridden[slot] = true
			end

			seen[item.id] = true
			table.insert(list, item)
		end

		if state.base then
			for _, asset in ipairs(state.base.assets) do
				local slot = slotOf(asset.typeId)

				if not seen[asset.id] and not (slot and overridden[slot]) then
					table.insert(list, asset)
				end
			end
		end

		table.sort(list, function(a, b)
			return priority(a.typeId) < priority(b.typeId)
		end)

		local loaded = {}

		for _, asset in ipairs(list) do
			local objects = Catalog.getObjects(asset.id)

			if objects then
				table.insert(loaded, {asset, objects})
			else
				table.insert(failures, (asset.name or tostring(asset.id)) .. " (download)")
				failedAssets[asset.id] = true
			end
		end

		assert(LocalPlayer.Character == char, "personagem mudou durante carregamento")

		-- Sempre retorna ao estado original antes de reconstruir.
		Skin.restore()

		if state.base then
			clearChildren(char, "Accessory")
			clearChildren(char, "Shirt")
			clearChildren(char, "Pants")
			clearChildren(char, "ShirtGraphic")
			clearChildren(char, "CharacterMesh")
			applyColors(state.base.colors)
		end

		for _, entry in ipairs(loaded) do
			local asset = entry[1]
			local objects = entry[2]

			local ok, err = pcall(applyAsset, asset.typeId, objects)

			if not ok then
				warn("[SkinChanger] Asset " .. tostring(asset.id) .. ": " .. tostring(err))
				table.insert(failures, asset.name or tostring(asset.id))
				failedAssets[asset.id] = true
			end
		end

		assert(LocalPlayer.Character == char, "personagem mudou durante aplicação")

		return failures, failedAssets
	end, debug.traceback)

	Skin.rendering = false

	if not success then
		error(result, 0)
	end

	return result, failed
end

local function copyState(state)
	local items = {}

	for index, item in ipairs(state.items) do
		items[index] = item
	end

	return {
		base = state.base,
		items = items,
	}
end

function Skin.commit(newState)
	assert(not Skin.rendering, "aguarde a aplicação atual terminar")

	local previous = copyState(Skin.state)
	Skin.state = newState

	local ok, failures, failed = pcall(Skin.render)

	if not ok then
		Skin.state = previous
		pcall(Skin.render)
		error(failures, 0)
	end

	for index = #newState.items, 1, -1 do
		if failed[newState.items[index].id] then
			table.remove(newState.items, index)
		end
	end

	table.insert(Skin.history, previous)

	if #Skin.history > 25 then
		table.remove(Skin.history, 1)
	end

	return failures
end

----------------------------------------------------------------
-- INTERFACE ORIGINAL
----------------------------------------------------------------

local ACCENTS = {
	Color3.fromRGB(139, 92, 246),
	Color3.fromRGB(168, 85, 247),
	Color3.fromRGB(99, 102, 241),
	Color3.fromRGB(217, 70, 239),
}

local C = {
	bg = Color3.fromRGB(15, 14, 20),
	side = Color3.fromRGB(20, 18, 28),
	card = Color3.fromRGB(27, 25, 37),
	input = Color3.fromRGB(35, 32, 48),
	line = Color3.fromRGB(52, 47, 72),
	text = Color3.fromRGB(240, 238, 250),
	muted = Color3.fromRGB(150, 144, 170),
	ok = Color3.fromRGB(74, 222, 128),
	bad = Color3.fromRGB(248, 113, 113),
}

local accentBindings = {}
local connections = {}

local function accent()
	return ACCENTS[Config.accent] or ACCENTS[1]
end

local function connect(signal, fn)
	local connection = signal:Connect(fn)
	table.insert(connections, connection)
	return connection
end

local function make(class, props, parent)
	local inst = Instance.new(class)

	for key, value in pairs(props or {}) do
		inst[key] = value
	end

	inst.Parent = parent
	return inst
end

local function bindAccent(inst, property)
	inst[property] = accent()
	table.insert(accentBindings, {inst, property})
	return inst
end

local function corner(inst, radius)
	make("UICorner", {
		CornerRadius = UDim.new(0, radius or 8),
	}, inst)

	return inst
end

local function stroke(inst, color)
	return make("UIStroke", {
		Color = color or C.line,
		Thickness = 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, inst)
end

local function tween(inst, props, time)
	if not Config.animations then
		for key, value in pairs(props) do
			inst[key] = value
		end
		return
	end

	TweenService:Create(
		inst,
		TweenInfo.new(time or 0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
		props
	):Play()
end

local function frame(parent, x, y, w, h, color)
	return make("Frame", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundColor3 = color or C.card,
		BorderSizePixel = 0,
		BackgroundTransparency = color == false and 1 or 0,
	}, parent)
end

local function card(parent, x, y, w, h)
	local result = corner(frame(parent, x, y, w, h), 10)
	stroke(result)
	return result
end

local function label(parent, text, x, y, w, h, size, color, bold)
	return make("TextLabel", {
		Text = text,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundTransparency = 1,
		TextColor3 = color or C.text,
		TextSize = size or 13,
		Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}, parent)
end

local function button(parent, text, x, y, w, h, primary, callback)
	local b = make("TextButton", {
		Text = text,
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundColor3 = C.input,
		TextColor3 = C.text,
		TextSize = 13,
		Font = Enum.Font.GothamMedium,
		AutoButtonColor = false,
		BorderSizePixel = 0,
	}, parent)

	corner(b, 8)

	if primary then
		bindAccent(b, "BackgroundColor3")
	else
		stroke(b)
	end

	connect(b.MouseEnter, function()
		tween(b, {BackgroundTransparency = 0.2}, 0.15)
	end)

	connect(b.MouseLeave, function()
		tween(b, {BackgroundTransparency = 0}, 0.15)
	end)

	connect(b.Activated, callback)
	return b
end

local function textbox(parent, placeholder, x, y, w, h)
	local box = make("TextBox", {
		PlaceholderText = placeholder,
		Text = "",
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundColor3 = C.input,
		TextColor3 = C.text,
		PlaceholderColor3 = C.muted,
		TextSize = 13,
		Font = Enum.Font.Gotham,
		ClearTextOnFocus = false,
		ClipsDescendants = true,
		BorderSizePixel = 0,
	}, parent)

	corner(box, 8)

	local outline = stroke(box)

	connect(box.Focused, function()
		tween(outline, {Color = accent()})
	end)

	connect(box.FocusLost, function()
		tween(outline, {Color = C.line})
	end)

	return box
end

local function image(parent, x, y, w, h, source)
	local img = make("ImageLabel", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundColor3 = C.input,
		BorderSizePixel = 0,
		Image = source or "",
		ScaleType = Enum.ScaleType.Fit,
	}, parent)

	return corner(img, 8)
end

local function scroller(parent, x, y, w, h, horizontal)
	local result = make("ScrollingFrame", {
		Position = UDim2.fromOffset(x, y),
		Size = UDim2.fromOffset(w, h),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ScrollBarThickness = 3,
		CanvasSize = UDim2.new(),
		AutomaticCanvasSize = horizontal and Enum.AutomaticSize.X or Enum.AutomaticSize.Y,
		ScrollingDirection = horizontal and Enum.ScrollingDirection.X or Enum.ScrollingDirection.Y,
	}, parent)

	bindAccent(result, "ScrollBarImageColor3")

	make("UIListLayout", {
		Padding = UDim.new(0, 6),
		SortOrder = Enum.SortOrder.LayoutOrder,
		FillDirection = horizontal and Enum.FillDirection.Horizontal or Enum.FillDirection.Vertical,
	}, result)

	return result
end

local function clearList(list)
	for _, child in ipairs(list:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function thumb(kind, id)
	return string.format("rbxthumb://type=%s&id=%d&w=420&h=420", kind, id)
end

----------------------------------------------------------------
-- JANELA
----------------------------------------------------------------

local WIDTH, HEIGHT, TOP = 580, 410, 46

local gui = make("ScreenGui", {
	Name = "SkinChanger",
	ResetOnSpawn = false,
	DisplayOrder = 999,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})

local parented = pcall(function()
	gui.Parent = (gethui and gethui()) or game:GetService("CoreGui")
end)

if not parented then
	gui.Parent = LocalPlayer:WaitForChild("PlayerGui")
end

local window = make("Frame", {
	AnchorPoint = Vector2.new(0.5, 0),
	Size = UDim2.fromOffset(WIDTH, HEIGHT),
	BackgroundColor3 = C.bg,
	BorderSizePixel = 0,
	ClipsDescendants = true,
	Active = true,
}, gui)

corner(window, 14)
bindAccent(stroke(window), "Color")

local uiScale = make("UIScale", {}, window)

local function currentScale()
	local camera = workspace.CurrentCamera
	if not camera then
		return Config.scale
	end

	local viewport = camera.ViewportSize
	return math.min(1, (viewport.X - 20) / WIDTH, (viewport.Y - 40) / HEIGHT) * Config.scale
end

local function updateScale()
	uiScale.Scale = currentScale()
end

updateScale()
window.Position = UDim2.new(0.5, 0, 0.5, -HEIGHT * currentScale() / 2)

if workspace.CurrentCamera then
	connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), updateScale)
end

local topBar = frame(window, 0, 0, WIDTH, TOP, C.side)
topBar.Active = true

bindAccent(corner(frame(topBar, 14, 17, 12, 12), 6), "BackgroundColor3")
label(topBar, "SKIN CHANGER", 34, 0, 200, TOP, 15, C.text, true)

do
	local dragging, start, origin

	connect(topBar.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then

			dragging = input
			start = input.Position
			origin = window.Position
		end
	end)

	connect(UserInputService.InputChanged, function(input)
		if dragging and (
			input.UserInputType == Enum.UserInputType.MouseMovement
			or input == dragging
		) then
			local delta = input.Position - start

			window.Position = UDim2.new(
				origin.X.Scale,
				origin.X.Offset + delta.X,
				origin.Y.Scale,
				origin.Y.Offset + delta.Y
			)
		end
	end)

	connect(UserInputService.InputEnded, function(input)
		if input == dragging or input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = nil
		end
	end)
end

----------------------------------------------------------------
-- NOTIFICAÇÕES E CARREGAMENTO
----------------------------------------------------------------

local toasts = make("Frame", {
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -16, 1, -16),
	Size = UDim2.fromOffset(270, 300),
	BackgroundTransparency = 1,
}, gui)

make("UIListLayout", {
	VerticalAlignment = Enum.VerticalAlignment.Bottom,
	Padding = UDim.new(0, 8),
	SortOrder = Enum.SortOrder.LayoutOrder,
}, toasts)

local toastOrder = 0

local function notify(message, kind)
	if not Config.notifications and kind ~= "error" then
		return
	end

	toastOrder += 1

	local holder = make("Frame", {
		Size = UDim2.fromOffset(270, 56),
		BackgroundTransparency = 1,
		LayoutOrder = toastOrder,
	}, toasts)

	local toast = card(holder, 290, 0, 270, 56)
	local bar = corner(frame(toast, 8, 10, 4, 36), 2)

	bar.BackgroundColor3 =
		(kind == "error" and C.bad)
		or (kind == "ok" and C.ok)
		or accent()

	label(toast, message, 22, 4, 238, 48, 12)
	tween(toast, {Position = UDim2.fromOffset(0, 0)}, 0.35)

	task.delay(3.5, function()
		if not holder.Parent then return end

		tween(toast, {Position = UDim2.fromOffset(290, 0)}, 0.3)
		task.wait(0.32)

		if holder.Parent then
			holder:Destroy()
		end
	end)
end

local overlay = make("TextButton", {
	Text = "",
	AutoButtonColor = false,
	Visible = false,
	ZIndex = 20,
	Position = UDim2.fromOffset(0, TOP),
	Size = UDim2.fromOffset(WIDTH, HEIGHT - TOP),
	BackgroundColor3 = C.bg,
	BackgroundTransparency = 0.25,
	BorderSizePixel = 0,
}, window)

local ring = corner(frame(overlay, WIDTH / 2 - 22, 130, 44, 44, false), 22)
local ringStroke = bindAccent(stroke(ring), "Color")
ringStroke.Thickness = 4

local ringGradient = make("UIGradient", {
	Transparency = NumberSequence.new(0, 1),
}, ringStroke)

local overlayText = label(overlay, "", 0, 188, WIDTH, 24, 13)
overlayText.TextXAlignment = Enum.TextXAlignment.Center

local busy = false

local function runBusy(message, callback)
	if busy then
		notify("Aguarde a operação atual terminar.")
		return
	end

	busy = true
	overlayText.Text = message
	overlay.Visible = true

	task.spawn(function()
		local spin = game:GetService("RunService").RenderStepped:Connect(function(deltaTime)
			ringGradient.Rotation = (ringGradient.Rotation + deltaTime * 360) % 360
		end)

		local ok, err = xpcall(callback, debug.traceback)

		spin:Disconnect()
		overlay.Visible = false
		busy = false

		if not ok then
			warn("[SkinChanger]", err)
			notify("Erro: " .. tostring(err), "error")
		end
	end)
end

----------------------------------------------------------------
-- ABAS
----------------------------------------------------------------

local sidebar = frame(window, 0, TOP, 140, HEIGHT - TOP, C.side)
local pages, tabs, onOpen = {}, {}, {}
local currentPage

local function selectTab(name)
	currentPage = name

	for key, page in pairs(pages) do
		page.Visible = key == name

		tween(tabs[key].button, {
			BackgroundTransparency = key == name and 0 or 1,
		})

		tabs[key].marker.Visible = key == name
	end

	pages[name].Position = UDim2.fromOffset(140, TOP + 12)
	tween(pages[name], {
		Position = UDim2.fromOffset(140, TOP),
	}, 0.3)

	if onOpen[name] then
		onOpen[name]()
	end
end

for index, name in ipairs({"User Changer", "Item Changer", "My Skin", "Settings"}) do
	local b = make("TextButton", {
		Text = name,
		Position = UDim2.fromOffset(10, 12 + (index - 1) * 44),
		Size = UDim2.fromOffset(120, 36),
		BackgroundColor3 = C.input,
		BackgroundTransparency = 1,
		TextColor3 = C.text,
		TextSize = 13,
		Font = Enum.Font.GothamMedium,
		AutoButtonColor = false,
	}, sidebar)

	corner(b, 8)

	local marker = corner(frame(b, 0, 9, 3, 18), 2)
	bindAccent(marker, "BackgroundColor3")

	tabs[name] = {
		button = b,
		marker = marker,
	}

	pages[name] = frame(window, 140, TOP, WIDTH - 140, HEIGHT - TOP, false)

	connect(b.Activated, function()
		selectTab(name)
	end)
end

local function report(failures, success)
	if #failures == 0 then
		notify(success, "ok")
	else
		notify("Aplicado com falhas em: " .. table.concat(failures, ", "), "error")
	end
end

----------------------------------------------------------------
-- USER CHANGER
----------------------------------------------------------------

local refreshItems

do
	local page = pages["User Changer"]

	label(page, "Copiar aparência por User ID", 14, 10, 412, 22, 15, C.text, true)

	local input = textbox(page, "Digite o User ID ou cole o link do perfil", 14, 40, 302, 36)
	local preview = card(page, 14, 88, 412, 190)
	local avatar = image(preview, 12, 12, 166, 166)

	local nameLabel = label(preview, "Nenhum usuário carregado", 192, 16, 208, 44, 15, C.text, true)
	local infoLabel = label(preview, "Informe um ID e toque em Visualizar.", 192, 66, 208, 110, 12, C.muted)

	infoLabel.TextYAlignment = Enum.TextYAlignment.Top

	local loadedUser

	local function fetch()
		local id = tonumber(
			input.Text:match("users/(%d+)")
			or input.Text:match("^%s*(%d+)%s*$")
		)

		assert(id and id > 0, "User ID inválido")

		if loadedUser and loadedUser.id == id then
			return loadedUser
		end

		local user, err = Catalog.getUser(id)
		assert(user, err)

		loadedUser = user
		avatar.Image = thumb("Avatar", id)
		nameLabel.Text = user.name

		local names = {}

		for _, asset in ipairs(user.assets) do
			table.insert(names, asset.name)
		end

		infoLabel.Text = "ID: " .. id
			.. "\n" .. #user.assets .. " itens aplicáveis\n"
			.. table.concat(names, ", ")

		return user
	end

	local function view()
		runBusy("Carregando usuário...", function()
			fetch()
		end)
	end

	button(page, "Visualizar", 324, 40, 102, 36, false, view)

	connect(input.FocusLost, function(enter)
		if enter then view() end
	end)

	button(page, "Aplicar skin", 14, 290, 202, 36, true, function()
		runBusy("Aplicando aparência...", function()
			local user = fetch()
			local failures = Skin.commit({
				base = user,
				items = {},
			})

			refreshItems()
			report(failures, "Skin de " .. user.name .. " aplicada.")
		end)
	end)

	button(page, "Restaurar anterior", 224, 290, 202, 36, false, function()
		runBusy("Restaurando...", function()
			local previous = Skin.history[#Skin.history]
			assert(previous, "não há aparência anterior")

			local current = Skin.state
			Skin.state = previous

			local ok, failures = pcall(Skin.render)

			if not ok then
				Skin.state = current
				error(failures, 0)
			end

			table.remove(Skin.history)
			refreshItems()
			report(failures, "Aparência anterior restaurada.")
		end)
	end)
end

----------------------------------------------------------------
-- ITEM CHANGER
----------------------------------------------------------------

do
	local page = pages["Item Changer"]

	local input = textbox(page, "IDs ou links, separados por vírgula/espaço", 14, 12, 302, 34)
	local previewList = scroller(page, 14, 54, 412, 108, true)

	label(page, "Itens equipados", 14, 204, 200, 22, 14, C.text, true)

	local equipped = scroller(page, 14, 230, 412, 124)
	local previewed = {}
	local previewedText

	local function parseIds(text)
		local ids, seen = {}, {}

		for token in text:gmatch("[^,;%s]+") do
			local id = tonumber(
				token:match("catalog/(%d+)")
				or token:match("library/(%d+)")
				or token:match("^(%d+)$")
			)

			if id and id > 0 and not seen[id] then
				seen[id] = true
				table.insert(ids, id)
			end
		end

		return ids
	end

	local function fetch()
		local ids = parseIds(input.Text)

		assert(#ids > 0, "informe pelo menos um ID válido")
		assert(#ids <= 20, "máximo de 20 IDs por vez")

		previewed = {}
		previewedText = nil

		clearList(previewList)

		for _, id in ipairs(ids) do
			local info, err = Catalog.getInfo(id)

			if info then
				table.insert(previewed, info)

				local itemCard = card(previewList, 0, 0, 300, 100)

				image(itemCard, 8, 8, 84, 84, thumb("Asset", id))
				label(itemCard, info.name, 100, 6, 192, 20, 13, C.text, true)

				local price = info.price and ("R$ " .. info.price) or "Sem preço"

				label(
					itemCard,
					info.typeName .. " • " .. price,
					100, 26, 192, 16, 11,
					info.compatible and C.muted or C.bad
				)

				label(itemCard, "Por " .. info.creator, 100, 42, 192, 16, 11, C.muted)
				label(itemCard, info.description, 100, 60, 192, 34, 10, C.muted)
			else
				notify(err, "error")
			end
		end

		previewedText = input.Text
	end

	refreshItems = function()
		clearList(equipped)

		if #Skin.state.items == 0 then
			label(equipped, "Nenhum item equipado.", 0, 0, 400, 30, 12, C.muted)
			return
		end

		for index, item in ipairs(Skin.state.items) do
			local row = card(equipped, 0, 0, 402, 44)
			row.LayoutOrder = index

			image(row, 5, 5, 34, 34, thumb("Asset", item.id))
			label(row, item.name, 48, 4, 254, 20, 12, C.text, true)
			label(row, item.typeName .. " • " .. item.id, 48, 23, 254, 16, 11, C.muted)

			button(row, "Remover", 312, 8, 82, 28, false, function()
				runBusy("Removendo item...", function()
					local state = copyState(Skin.state)

					for i = #state.items, 1, -1 do
						if state.items[i].id == item.id then
							table.remove(state.items, i)
						end
					end

					local failures = Skin.commit(state)
					refreshItems()
					report(failures, item.name .. " removido.")
				end)
			end)
		end
	end

	local function view()
		runBusy("Buscando itens...", fetch)
	end

	button(page, "Visualizar", 324, 12, 102, 34, false, view)

	connect(input.FocusLost, function(enter)
		if enter then view() end
	end)

	button(page, "Equipar itens", 14, 168, 412, 32, true, function()
		runBusy("Equipando...", function()
			if previewedText ~= input.Text then
				fetch()
			end

			local state = copyState(Skin.state)
			local count = 0

			for _, info in ipairs(previewed) do
				if not info.compatible then
					notify(info.name .. ": tipo não suportado (" .. info.typeName .. ")", "error")
				else
					local slot = slotOf(info.typeId)

					for i = #state.items, 1, -1 do
						local other = state.items[i]

						if other.id == info.id
							or (slot and slotOf(other.typeId) == slot) then
							table.remove(state.items, i)
						end
					end

					table.insert(state.items, info)
					count += 1
				end
			end

			assert(count > 0, "nenhum item compatível")

			local failures = Skin.commit(state)
			refreshItems()
			report(failures, "Itens equipados com sucesso.")
		end)
	end)

	button(page, "Remover todos", 316, 203, 110, 24, false, function()
		runBusy("Removendo...", function()
			local failures = Skin.commit({
				base = Skin.state.base,
				items = {},
			})

			refreshItems()
			report(failures, "Itens removidos.")
		end)
	end)

	refreshItems()
end

----------------------------------------------------------------
-- MY SKIN
----------------------------------------------------------------

do
	local page = pages["My Skin"]

	local holder = card(page, 14, 12, 210, 340)

	local viewport = make("ViewportFrame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Ambient = Color3.fromRGB(180, 175, 200),
		LightColor = Color3.new(1, 1, 1),
		Active = true,
	}, holder)

	local camera = make("Camera", {
		FieldOfView = 35,
	}, viewport)

	viewport.CurrentCamera = camera

	local world = make("WorldModel", {}, viewport)
	local angle = 0
	local center = Vector3.new()
	local forward = Vector3.new(0, 0, -1)

	label(page, "Arraste o avatar para girar", 234, 12, 192, 18, 11, C.muted)

	local list = scroller(page, 234, 34, 192, 232)

	local function aim()
		local direction = CFrame.Angles(0, angle, 0):VectorToWorldSpace(forward)
		camera.CFrame = CFrame.lookAt(center + direction * 12, center)
	end

	local function refresh()
		for _, child in ipairs(world:GetChildren()) do
			child:Destroy()
		end

		clearList(list)

		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")

		if not root then
			return
		end

		char.Archivable = true

		local clone = char:Clone()

		for _, descendant in ipairs(clone:GetDescendants()) do
			if descendant:IsA("LuaSourceContainer") or descendant:IsA("Tool") then
				descendant:Destroy()
			end
		end

		local cloneRoot = clone:FindFirstChild("HumanoidRootPart")

		if cloneRoot then
			cloneRoot.Anchored = true
		end

		clone.Parent = world

		center = clone:GetPivot().Position
		forward = root.CFrame.LookVector

		aim()

		local rows, seen = {}, {}

		for _, item in ipairs(Skin.state.items) do
			table.insert(rows, item.name .. "\n" .. item.typeName .. " (item)")
			seen[item.id] = true
		end

		if Skin.state.base then
			for _, asset in ipairs(Skin.state.base.assets) do
				if not seen[asset.id] then
					table.insert(rows, asset.name .. "\n" .. asset.typeName .. " (usuário)")
				end
			end
		else
			for _, child in ipairs(char:GetChildren()) do
				if child:IsA("Accessory") or child:IsA("Clothing") then
					table.insert(rows, child.Name .. "\n" .. child.ClassName)
				end
			end
		end

		for index, text in ipairs(rows) do
			local row = card(list, 0, 0, 184, 40)
			row.LayoutOrder = index
			label(row, text, 8, 2, 170, 36, 11)
		end
	end

	onOpen["My Skin"] = refresh

	local dragX

	connect(viewport.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragX = input.Position.X
		end
	end)

	connect(UserInputService.InputChanged, function(input)
		if dragX and (
			input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch
		) then
			angle -= (input.Position.X - dragX) * 0.012
			dragX = input.Position.X
			aim()
		end
	end)

	connect(UserInputService.InputEnded, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragX = nil
		end
	end)

	button(page, "Atualizar preview", 234, 276, 192, 34, false, refresh)

	button(page, "Restaurar original", 234, 318, 192, 34, true, function()
		runBusy("Restaurando original...", function()
			Skin.commit({
				base = nil,
				items = {},
			})

			refreshItems()
			refresh()
			notify("Aparência original restaurada.", "ok")
		end)
	end)
end

----------------------------------------------------------------
-- SETTINGS
----------------------------------------------------------------

local unload
local alive = true
local minimized = false

do
	local page = pages["Settings"]

	label(page, "Cor de destaque", 14, 10, 200, 26, 13, C.text, true)

	for index, color in ipairs(ACCENTS) do
		local swatch = button(
			page,
			"",
			270 + (index - 1) * 40,
			8,
			30,
			30,
			false,
			function()
				local old = accent()
				Config.accent = index

				for _, binding in ipairs(accentBindings) do
					if binding[1] and binding[1].Parent and binding[1][binding[2]] == old then
						binding[1][binding[2]] = accent()
					end
				end

				saveConfig()
			end
		)

		swatch.BackgroundColor3 = color
	end

	local function toggle(text, key, y)
		label(page, text, 14, y, 300, 30, 13)

		local b

		b = button(page, "", 346, y, 80, 30, false, function()
			Config[key] = not Config[key]
			b.Text = Config[key] and "Ligado" or "Desligado"
			saveConfig()
		end)

		b.Text = Config[key] and "Ligado" or "Desligado"
	end

	toggle("Animações da interface", "animations", 50)
	toggle("Notificações (erros sempre aparecem)", "notifications", 88)
	toggle("Manter skin ao renascer", "keepOnRespawn", 126)
	toggle("Restaurar original ao fechar", "restoreOnClose", 164)

	label(page, "Tamanho da interface", 14, 202, 220, 30, 13)

	local scaleLabel = label(page, "", 290, 202, 60, 30, 13)

	local function setScale(delta)
		Config.scale = math.floor(math.clamp(Config.scale + delta, 0.7, 1.3) * 10 + 0.5) / 10

		scaleLabel.Text = math.floor(Config.scale * 100 + 0.5) .. "%"
		updateScale()
		saveConfig()
	end

	button(page, "-", 246, 202, 34, 30, false, function()
		setScale(-0.1)
	end)

	button(page, "+", 392, 202, 34, 30, false, function()
		setScale(0.1)
	end)

	scaleLabel.Text = math.floor(Config.scale * 100 + 0.5) .. "%"

	label(page, "Tecla para mostrar/ocultar", 14, 240, 300, 30, 13)

	local waiting = false
	local keyButton

	keyButton = button(page, Config.toggleKey, 306, 240, 120, 30, false, function()
		waiting = true
		keyButton.Text = "Pressione..."
	end)

	connect(UserInputService.InputBegan, function(input, processed)
		if input.UserInputType ~= Enum.UserInputType.Keyboard then
			return
		end

		if waiting then
			waiting = false

			if input.KeyCode ~= Enum.KeyCode.Escape then
				Config.toggleKey = input.KeyCode.Name
			end

			keyButton.Text = Config.toggleKey
			saveConfig()
		elseif not processed and input.KeyCode.Name == Config.toggleKey then
			window.Visible = not window.Visible
		end
	end)

	button(page, "Descarregar script", 14, 310, 412, 34, false, function()
		unload()
	end)
end

----------------------------------------------------------------
-- MINIMIZAR / FECHAR
----------------------------------------------------------------

unload = function()
	if not alive then
		return
	end

	alive = false

	if Config.restoreOnClose then
		pcall(Skin.restore)
	end

	for _, connection in ipairs(connections) do
		if connection.Connected then
			connection:Disconnect()
		end
	end

	gui:Destroy()
	ENV.SkinChangerUnload = nil
end

ENV.SkinChangerUnload = unload

button(topBar, "–", WIDTH - 80, 9, 30, 28, false, function()
	minimized = not minimized

	tween(window, {
		Size = UDim2.fromOffset(WIDTH, minimized and TOP or HEIGHT),
	}, 0.3)
end)

button(topBar, "X", WIDTH - 42, 9, 30, 28, false, function()
	if busy then
		notify("Aguarde a operação atual terminar.")
		return
	end

	tween(uiScale, {Scale = 0}, 0.25)

	task.delay(Config.animations and 0.26 or 0, unload)
end)

----------------------------------------------------------------
-- CICLO DE VIDA / RESPAWN
----------------------------------------------------------------

local characterConnection
local removingConnection
local respawnGeneration = 0

local function waitAppearance()
	local started = os.clock()

	while not LocalPlayer:HasAppearanceLoaded() and os.clock() - started < 8 do
		task.wait(0.1)
	end

	task.wait(0.5)
end

local function handleCharacter(char)
	respawnGeneration += 1

	local thisGeneration = respawnGeneration

	task.spawn(function()
		local humanoid = char:WaitForChild("Humanoid", 10)

		if not humanoid then
			return
		end

		waitAppearance()

		while busy and alive do
			task.wait(0.1)
		end

		if not alive
			or LocalPlayer.Character ~= char
			or thisGeneration ~= respawnGeneration then
			return
		end

		runBusy("Personagem renasceu...", function()
			if not alive or LocalPlayer.Character ~= char then
				return
			end

			-- Cada personagem recebe seu próprio snapshot.
			if not Skin.snap or Skin.snap.char ~= char then
				Skin.takeSnapshot(char)
			end

			if Config.keepOnRespawn then
				local failures = Skin.render()

				if #failures > 0 then
					report(failures, "")
				end
			else
				Skin.state = {
					base = nil,
					items = {},
				}

				Skin.history = {}
				refreshItems()
			end
		end)
	end)
end

characterConnection = connect(LocalPlayer.CharacterAdded, handleCharacter)

removingConnection = connect(LocalPlayer.CharacterRemoving, function(char)
	respawnGeneration += 1

	if Skin.snap and Skin.snap.char == char then
		Skin.snap = nil
	end
end)

selectTab("User Changer")

uiScale.Scale = 0
tween(uiScale, {
	Scale = currentScale(),
}, 0.4)

runBusy("Salvando aparência original...", function()
	local char = LocalPlayer.Character

	if not char then
		char = LocalPlayer.CharacterAdded:Wait()
	end

	waitAppearance()

	if LocalPlayer.Character ~= char then
		char = LocalPlayer.Character
	end

	assert(char, "personagem não encontrado")

	if not Skin.snap or Skin.snap.char ~= char then
		assert(Skin.takeSnapshot(char), "não foi possível salvar aparência original")
	end

	notify("Skin Changer pronto.", "ok")
end)
