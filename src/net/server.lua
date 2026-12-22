-- TCP server (IPv4/IPv6, see transport.lua) used by single-player and standalone multiplayer sessions.
local standalone = ... == nil
if standalone then
	local script_dir = debug.getinfo(1, "S").source:match("^@(.*[/\\])") or ""
	package.path = package.path .. ";" .. script_dir .. "../../?.lua"
end

local protocol = require("engine.protocol")
local transport = require("src.net.transport")
local PORT = 9111
local entity_definitions = require("src.data.entities")
local item_definitions = require("src.data.items")
local block_definitions = require("src.data.blocks")
local crops = require("src.data.crops")
local gathering = require("src.core.gathering")
local worldgen = require("src.core.worldgen")
local spawning = require("src.core.spawning")
local falling_apples = require("src.core.falling_apples")
local collision = require("src.core.collision")
local hazards = require("src.core.hazards")
local voice_codec = require("src.core.voice_codec")
local TILE_SIZE = 64

local server = {
	player = {},
	entities = {},
	next_player_id = 0,
	next_entity_id = 0,
	snapshot_timer = 0,
	clock = 0,
	map_edits = {},
	sent_tiles = {},
	port = nil,
	address = nil,
	local_ip = nil,
	is_lan = false,
}

local function send_player(peer, player)
	peer:send(protocol.code({
		type = "player",
		id = player.id,
		username = player.username,
		x = player.x,
		y = player.y,
		rotation = player.rotation or 0,
		item = player.item or "-",
		hp = player.hp,
		maxhp = player.maxhp,
	}))
end

local function broadcast(packet, except_peer)
	local encoded = protocol.code(packet)
	for peer in pairs(server.player) do
		if peer ~= except_peer then peer:send(encoded) end
	end
end

local function send_pickup(peer, item, count)
	if not peer or not item then return end
	peer:send(protocol.code({
		action = "pickup",
		item = item,
		count = math.max(1, math.floor(tonumber(count) or 1)),
	}))
end

local function normalize_username(raw)
	local name = tostring(raw or ""):gsub("[%c]", ""):sub(1, 32)
	if name == "" then name = "player" end
	return name
end

--- True when another initialized player already uses `name` (case-insensitive).
local function username_taken(name, except_peer)
	local lower = tostring(name):lower()
	for peer, other in pairs(server.player) do
		if peer ~= except_peer and other.initialized
			and tostring(other.username):lower() == lower then
			return true
		end
	end
	return false
end

--- Returns `requested` made unique by appending 2, 3, ... when needed.
local function unique_username(requested, peer)
	requested = normalize_username(requested)
	if not username_taken(requested, peer) then return requested end
	local n = 2
	while true do
		local suffix = tostring(n)
		local candidate = requested:sub(1, 32 - #suffix) .. suffix
		if not username_taken(candidate, peer) then return candidate end
		n = n + 1
	end
end

local function tile_key(ix, iy)
	return ix .. "," .. iy
end

--- Returns the ground block/rotation and the prop/rotation for a tile.
--- Both layers are independent: placing a ground block never erases the prop.
local function get_tile(ix, iy)
	local edit = server.map_edits[tile_key(ix, iy)]
	local ground, ground_rotation = worldgen.block_at(server.seed, ix, iy), 0
	local prop, prop_rotation = false, 0
	if worldgen.prop_at then prop = worldgen.prop_at(server.seed, ix, iy) end
	if edit then
		if edit.block then
			ground, ground_rotation = edit.block, edit.rotation or 0
		end
		if edit.prop ~= nil then
			prop, prop_rotation = edit.prop, edit.prop_rotation or 0
		end
	end
	local prop_hp
	if prop then
		local definition = block_definitions[prop]
		prop_hp = (edit and edit.prop_hp) or (definition and definition.hp)
	end
	return ground, ground_rotation, prop, prop_rotation, prop_hp
end

--- Collision lookup for src/core/collision.lua. Constructions are only ever
--- placed by players, so they always live in map_edits (no worldgen query).
local function construction_at(ix, iy)
	local edit = server.map_edits[tile_key(ix, iy)]
	local name = edit and edit.prop
	local definition = name and block_definitions[name]
	if definition and definition.shape then
		return definition, edit.prop_rotation or 0
	end
end

--- True when a construction may be built on a tile: the prop layer is empty
--- and no other player stands on it (nobody can be walled in). The builder
--- itself is checked by its client, which knows its up-to-date position
--- (the server copy lags behind by a few move packets).
local function can_build(ix, iy, builder)
	local _, _, prop = get_tile(ix, iy)
	if prop then return false end
	for _, other in pairs(server.player) do
		if other ~= builder and other.initialized and other.x and other.y
			and collision.box_overlaps_tile(other.x, other.y, collision.PLAYER_HALF, ix, iy) then
			return false
		end
	end
	return true
end

local function send_tile_batch(peer, tiles)
	if #tiles == 0 then return end
	local records = {}
	for i, tile in ipairs(tiles) do
		-- ix,iy,layer,block,rotation[,hp] (hp only for damageable props)
		if tile.hp then
			records[i] = table.concat({ tile.ix, tile.iy, tile.layer, tile.block, tile.rotation, tile.hp }, ",")
		else
			records[i] = table.concat({ tile.ix, tile.iy, tile.layer, tile.block, tile.rotation }, ",")
		end
	end
	peer:send(protocol.code({ action = "map_chunk", tiles = table.concat(records, "|") }))
end

local function sync_map(peer, player, radius_x, radius_y)
	if not player or not player.initialized then return end
	local rx = math.max(3, math.min(32, math.floor(tonumber(radius_x) or 8)))
	local ry = math.max(3, math.min(32, math.floor(tonumber(radius_y) or 6)))
	local center_x, center_y = math.floor(player.x / TILE_SIZE), math.floor(player.y / TILE_SIZE)
	local sent = server.sent_tiles[peer] or {}
	server.sent_tiles[peer] = sent
	local batch = {}

	local function flush()
		send_tile_batch(peer, batch)
		batch = {}
	end

	for ix = center_x - rx, center_x + rx do
		for iy = center_y - ry, center_y + ry do
			local key = tile_key(ix, iy)
			if not sent[key] then
				sent[key] = true
				local block, rotation, prop, prop_rotation, prop_hp = get_tile(ix, iy)
				batch[#batch + 1] = { ix = ix, iy = iy, layer = "block", block = block, rotation = rotation }
				if prop then
					batch[#batch + 1] = { ix = ix, iy = iy, layer = "prop", block = prop,
						rotation = prop_rotation, hp = prop_hp }
				end
				if #batch >= 96 then flush() end
			end
		end
	end
	flush()
end

local function place_block(peer, data)
	local player = server.player[peer]
	local ix, iy = tonumber(data.ix), tonumber(data.iy)
	local block_name = data.block
	local block = block_definitions[block_name]
	if not player or not player.initialized or not ix or not iy or not block then return end
	if ix ~= math.floor(ix) or iy ~= math.floor(iy) then return end

	local dx = (ix - math.floor(player.x / TILE_SIZE)) * TILE_SIZE
	local dy = (iy - math.floor(player.y / TILE_SIZE)) * TILE_SIZE
	if dx * dx + dy * dy > (32 * TILE_SIZE) ^ 2 then return end

	if block.construction and not can_build(ix, iy, player) then return end

	local rotation = block.rotatable and (math.floor(tonumber(data.rotation) or 0) % 4) or 0
	local layer = data.layer or block.layer or "block"
	if layer ~= "prop" then layer = "block" end
	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	if layer == "prop" then
		edit.prop = block_name
		edit.prop_rotation = rotation
		edit.prop_hp = block.hp
		edit.prop_age = nil
	else
		edit.block = block_name
		edit.rotation = rotation
	end
	server.map_edits[key] = edit
	for other_peer, sent in pairs(server.sent_tiles) do sent[key] = true end
	broadcast({ action = "map_tile", ix = ix, iy = iy, layer = layer, block = block_name, rotation = rotation })
end

local function remove_prop(peer, data)
	local player = server.player[peer]
	local ix, iy = tonumber(data.ix), tonumber(data.iy)
	if not player or not player.initialized or not ix or not iy then return end
	if ix ~= math.floor(ix) or iy ~= math.floor(iy) then return end

	local dx = (ix - math.floor(player.x / TILE_SIZE)) * TILE_SIZE
	local dy = (iy - math.floor(player.y / TILE_SIZE)) * TILE_SIZE
	if dx * dx + dy * dy > (32 * TILE_SIZE) ^ 2 then return end

	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	edit.prop = false
	edit.prop_rotation = 0
	edit.prop_hp = nil
	edit.prop_age = nil
	server.map_edits[key] = edit
	broadcast({ action = "prop_remove", ix = ix, iy = iy })
end

--- Hand pickup of a ground prop (e.g. pebble): validates proximity, removes
--- the prop for everyone and grants its `pickup` item to the requester.
local function pickup_prop(peer, data)
	local player = server.player[peer]
	local ix, iy = tonumber(data.ix), tonumber(data.iy)
	if not player or not player.initialized or not ix or not iy then return end
	if ix ~= math.floor(ix) or iy ~= math.floor(iy) then return end

	local center_x, center_y = ix * TILE_SIZE + TILE_SIZE / 2, iy * TILE_SIZE + TILE_SIZE / 2
	local dx, dy = player.x - center_x, player.y - center_y
	if dx * dx + dy * dy > 80 * 80 then return end

	local _, _, prop = get_tile(ix, iy)
	local definition = prop and block_definitions[prop]
	if not definition or not definition.pickup then return end

	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	edit.prop = false
	edit.prop_rotation = 0
	edit.prop_hp = nil
	edit.prop_age = nil
	server.map_edits[key] = edit
	for _, sent in pairs(server.sent_tiles) do sent[key] = true end
	broadcast({ action = "prop_remove", ix = ix, iy = iy })
	local count = gathering.roll_pickup_count(definition, math.random)
	if count > 0 then send_pickup(peer, definition.pickup, count) end
end

--- Hand-harvests a non-crop prop marked `harvest`: removes it for
--- everyone and sends the rolled drops to the requester.
local function harvest_prop(peer, data)
	local player = server.player[peer]
	local ix, iy = tonumber(data.ix), tonumber(data.iy)
	if not player or not player.initialized or not ix or not iy then return end
	if ix ~= math.floor(ix) or iy ~= math.floor(iy) then return end

	local center_x, center_y = ix * TILE_SIZE + TILE_SIZE / 2, iy * TILE_SIZE + TILE_SIZE / 2
	local dx, dy = player.x - center_x, player.y - center_y
	if dx * dx + dy * dy > (6 * TILE_SIZE) ^ 2 then return end

	local _, _, prop = get_tile(ix, iy)
	local definition = prop and block_definitions[prop]
	if not definition or not definition.harvest or definition.crop then return end

	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	edit.prop = false
	edit.prop_rotation = 0
	edit.prop_hp = nil
	edit.prop_age = nil
	server.map_edits[key] = edit
	broadcast({ action = "prop_remove", ix = ix, iy = iy })

	for _, drop in ipairs(gathering.roll_drops(definition, math.random)) do
		send_pickup(peer, drop.item, drop.count)
	end
end

--- Plants a seed on an empty grass tile within reach. The crop starts at
--- its first growth stage; simulate() advances stages over time.
local function plant_crop(peer, data)
	local player = server.player[peer]
	local ix, iy = tonumber(data.ix), tonumber(data.iy)
	local crop = crops[tostring(data.crop or "")]
	if not player or not player.initialized or not crop or not ix or not iy then return end
	if ix ~= math.floor(ix) or iy ~= math.floor(iy) then return end

	local center_x, center_y = ix * TILE_SIZE + TILE_SIZE / 2, iy * TILE_SIZE + TILE_SIZE / 2
	local dx, dy = player.x - center_x, player.y - center_y
	if dx * dx + dy * dy > (6 * TILE_SIZE) ^ 2 then return end

	local ground, _, prop = get_tile(ix, iy)
	local soil = crop.soil or { grass = true }
	if not ground or not soil[ground] then return end
	if prop then return end
	if not crop.stages or not crop.stages[1] then return end

	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	edit.prop = crop.stages[1]
	edit.prop_rotation = 0
	edit.prop_hp = nil
	edit.prop_age = 0
	server.map_edits[key] = edit
	broadcast({
		action = "map_tile", ix = ix, iy = iy,
		layer = "prop", block = crop.stages[1], rotation = 0,
	})
end

--- Harvests a mature crop by hand: removes it for everyone and sends the
--- harvested produce and replacement seeds to the requester.
local function harvest_crop(peer, data)
	local player = server.player[peer]
	local ix, iy = tonumber(data.ix), tonumber(data.iy)
	if not player or not player.initialized or not ix or not iy then return end
	if ix ~= math.floor(ix) or iy ~= math.floor(iy) then return end

	local center_x, center_y = ix * TILE_SIZE + TILE_SIZE / 2, iy * TILE_SIZE + TILE_SIZE / 2
	local dx, dy = player.x - center_x, player.y - center_y
	if dx * dx + dy * dy > (6 * TILE_SIZE) ^ 2 then return end

	local _, _, prop = get_tile(ix, iy)
	local definition = prop and block_definitions[prop]
	local crop = definition and definition.crop and crops[definition.crop]
	if not crop or not definition.harvest then return end

	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	edit.prop = false
	edit.prop_rotation = 0
	edit.prop_hp = nil
	edit.prop_age = nil
	server.map_edits[key] = edit
	broadcast({ action = "prop_remove", ix = ix, iy = iy })

	local produce_count = math.random(crop.yield_min or 1, crop.yield_max or 1)
	send_pickup(peer, crop.produce, produce_count)
	if crop.seed then
		local seed_count = math.random(crop.seed_min or 1, crop.seed_max or 1)
		send_pickup(peer, crop.seed, seed_count)
	end
end

--- Applies authoritative axe damage to a prop (tree). The server keeps the
--- remaining HP, broadcasts it, and spawns the loot when the prop breaks.
local function damage_prop(peer, data)
	local player = server.player[peer]
	local ix, iy = tonumber(data.ix), tonumber(data.iy)
	local amount = math.min(100, math.max(0, tonumber(data.amount) or 0))
	if not player or not player.initialized or not ix or not iy or amount == 0 then return end
	if ix ~= math.floor(ix) or iy ~= math.floor(iy) then return end

	local dx = (ix - math.floor(player.x / TILE_SIZE)) * TILE_SIZE
	local dy = (iy - math.floor(player.y / TILE_SIZE)) * TILE_SIZE
	if dx * dx + dy * dy > (12 * TILE_SIZE) ^ 2 then return end

	local _, _, prop, _, prop_hp = get_tile(ix, iy)
	local definition = prop and block_definitions[prop]
	if not definition or not definition.hp then return end

	local hp = prop_hp or definition.hp
	if hp <= 0 then return end
	hp = hp - amount

	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	if hp <= 0 then
		edit.prop = false
		edit.prop_rotation = 0
		edit.prop_hp = nil
		edit.prop_age = nil
		server.map_edits[key] = edit
		for _, sent in pairs(server.sent_tiles) do sent[key] = true end
		broadcast({ action = "prop_remove", ix = ix, iy = iy })

		-- Roll the prop definition's drops (e.g. 1-2 sticks from a tree).
		for _, drop in ipairs(gathering.roll_drops(definition, math.random)) do
			for _ = 1, drop.count do
				server.spawn_entity({
					type = "item",
					item = drop.item,
					x = ix * TILE_SIZE + TILE_SIZE / 2 + math.random(-16, 16),
					y = iy * TILE_SIZE + TILE_SIZE / 2 + math.random(-16, 16),
				})
			end
		end
	else
		edit.prop_hp = hp
		server.map_edits[key] = edit
		broadcast({ action = "prop_hp", ix = ix, iy = iy, hp = hp, maxhp = definition.hp })
	end
end

local function broadcast_entity(entity)
	broadcast({
		action = "entity_state",
		entity_id = entity.id,
		entity_type = entity.type,
		item = entity.item,
		count = entity.count,
		x = entity.x,
		y = entity.y,
		hp = entity.hp,
		maxhp = entity.maxhp,
		rotation = entity.rotation,
	})
end

local function remove_entity(id)
	if not server.entities[id] then return end
	server.entities[id] = nil
	broadcast({ action = "entity_remove", entity_id = id })
end

local function spawn_entity(args)
	local definition = entity_definitions[args.type]
	if not definition or args.type == "player" then return nil end
	if args.type == "item" and not item_definitions[args.item] then return nil end

	local x, y = tonumber(args.x), tonumber(args.y)
	if not x or not y then return nil end

	-- Ground items may carry a stack count and a short no-pickup delay (used
	-- when a player drops something so it is not instantly collected again).
	local count, pickup_delay
	if args.type == "item" then
		count = math.max(1, math.floor(tonumber(args.count) or 1))
		pickup_delay = math.max(0, math.min(10, tonumber(args.pickup_delay) or 0))
	end

	server.next_entity_id = server.next_entity_id + 1
	local entity = {
		id = server.next_entity_id,
		type = args.type,
		item = args.item,
		count = count,
		pickup_delay = pickup_delay,
		x = x,
		y = y,
		hp = definition.hp,
		maxhp = definition.hp,
		rotation = tonumber(args.rotation) or 0,
		timer = 0,
		goal_timer = 0,
		target_id = tonumber(args.target_id),
		natural = args.natural and true or nil,
	}
	server.entities[entity.id] = entity
	broadcast_entity(entity)
	return entity
end

server.spawn_entity = spawn_entity

local function nearest_player(x, y)
	local nearest, nearest_distance
	for _, player in pairs(server.player) do
		if player.initialized then
			local dx, dy = player.x - x, player.y - y
			local distance = dx * dx + dy * dy
			if not nearest_distance or distance < nearest_distance then
				nearest, nearest_distance = player, distance
			end
		end
	end
	return nearest, nearest_distance and math.sqrt(nearest_distance)
end

local function move_towards(entity, x, y, speed, dt)
	local dx, dy = x - entity.x, y - entity.y
	local distance = math.sqrt(dx * dx + dy * dy)
	if distance > 1 then
		local step = math.min(distance, speed * dt)
		-- Walking mobs collide with constructions like the player does.
		entity.x, entity.y = collision.move(construction_at, entity.x, entity.y,
			dx / distance * step, dy / distance * step, collision.MOB_HALF)
	end
end

local function wander(entity, dt)
	entity.goal_timer = entity.goal_timer - dt
	if entity.goal_timer <= 0 then
		entity.goal_x = entity.x + math.random(-320, 320)
		entity.goal_y = entity.y + math.random(-320, 320)
		entity.goal_timer = math.random(6, 7)
	end
	move_towards(entity, entity.goal_x, entity.goal_y, 50, dt)
end

--- Applies server-authoritative damage to a player and tells both the victim
--- (so it can play the hit/death flow) and every other client (so remote
--- health bars update).
local function damage_player(player, amount)
	if not player or not player.hp or player.hp <= 0 then return end
	amount = math.max(0, tonumber(amount) or 0)
	if amount == 0 then return end

	local hp = player.hp - amount
	if hp < 0 then hp = 0 end
	local effective = player.hp - hp
	player.hp = hp

	if player.peer then
		player.peer:send(protocol.code({
			action = "player_damage",
			amount = effective,
			hp = player.hp,
			maxhp = player.maxhp,
		}))
	end
	broadcast({
		type = "player",
		id = player.id,
		username = player.username,
		x = player.x,
		y = player.y,
		rotation = player.rotation or 0,
		item = player.item or "-",
		hp = player.hp,
		maxhp = player.maxhp,
	}, player.peer)
end

--- PvP: one player's weapon hits another player's entity.
local function apply_player_damage(peer, data)
	local attacker = server.player[peer]
	local target_id = tonumber(data.target_id)
	local amount = math.min(50, math.max(0, tonumber(data.amount) or 0))
	if not attacker or not attacker.initialized or not target_id or amount == 0 then return end

	local target
	for _, player in pairs(server.player) do
		if player.id == target_id then target = player; break end
	end
	if not target or target == attacker or not target.initialized then return end
	if not target.hp or target.hp <= 0 then return end

	-- Sword reach is 100 px; allow some slack for network latency.
	local dx, dy = target.x - attacker.x, target.y - attacker.y
	if dx * dx + dy * dy > 160 * 160 then return end

	damage_player(target, amount)
end

--- Client-reported heal (e.g. eating an apple in multiplayer).
local function heal_player(peer, data)
	local player = server.player[peer]
	local amount = math.min(100, math.max(0, tonumber(data.amount) or 0))
	if not player or not player.initialized or amount == 0 then return end
	if not player.hp or player.hp <= 0 then return end

	player.hp = player.hp + amount
	broadcast({
		type = "player",
		id = player.id,
		username = player.username,
		x = player.x,
		y = player.y,
		rotation = player.rotation or 0,
		item = player.item or "-",
		hp = player.hp,
		maxhp = player.maxhp,
	}, peer)
end

--- Finds an initialized player by case-insensitive username.
local function find_player_by_username(name)
	name = tostring(name or ""):lower()
	if name == "" then return nil end
	for _, player in pairs(server.player) do
		if player.initialized and tostring(player.username):lower() == name then
			return player
		end
	end
	return nil
end

--- `/tp`: moves the requesting player to another player or to explicit
--- coordinates. The server owns positions, so the client only receives the
--- final point (and everybody else gets a normal player update).
local function teleport_player(peer, data)
	local player = server.player[peer]
	if not player or not player.initialized then return end
	if not player.hp or player.hp <= 0 then return end

	local target
	local target_id = tonumber(data.target_id)
	if target_id then
		for _, other in pairs(server.player) do
			if other.id == target_id then target = other; break end
		end
	end
	if not target and data.target_name ~= nil then
		target = find_player_by_username(data.target_name)
	end

	local x, y
	if target then
		if target == player or not target.initialized or not target.hp or target.hp <= 0 then
			peer:send(protocol.code({
				action = "command_message",
				message = "tp: target unavailable",
			}))
			return
		end
		-- Stand next to the target instead of exactly on top of them.
		x, y = target.x - 64, target.y
	else
		x, y = tonumber(data.x), tonumber(data.y)
		if not x or not y or x ~= x or y ~= y
			or math.abs(x) > 1e7 or math.abs(y) > 1e7 then
			peer:send(protocol.code({
				action = "command_message",
				message = "tp: unknown player or invalid coordinates",
			}))
			return
		end
	end

	player.x, player.y = x, y
	peer:send(protocol.code({ action = "teleport", x = x, y = y }))
	broadcast({
		type = "player",
		id = player.id,
		username = player.username,
		x = x,
		y = y,
		rotation = player.rotation or 0,
		item = player.item or "-",
		hp = player.hp,
		maxhp = player.maxhp,
	}, peer)
	-- Stream the destination area right away instead of waiting for the
	-- next movement packet.
	sync_map(peer, player, 16, 12)
end

local VOICE_REFILL_PER_SECOND = 50
local VOICE_MAX_TOKENS = 50

local function allow_voice_packet(player)
	local now = server.clock or 0
	local last = player.voice_time or now
	local tokens = (player.voice_tokens or VOICE_MAX_TOKENS)
		+ math.max(0, now - last) * VOICE_REFILL_PER_SECOND
	if tokens > VOICE_MAX_TOKENS then tokens = VOICE_MAX_TOKENS end
	player.voice_time = now
	if tokens < 1 then
		player.voice_tokens = tokens
		return false
	end
	player.voice_tokens = tokens - 1
	return true
end

--- Relays a proximity voice frame from one player to nearby listeners.
local function relay_voice(peer, data)
	local player = server.player[peer]
	if not player or not player.initialized then return end
	if not player.hp or player.hp <= 0 then return end
	if not player.x or not player.y then return end

	local audio = data.audio
	if type(audio) == "number" then audio = tostring(audio) end
	if not voice_codec.valid_audio_payload(audio) then return end
	if not allow_voice_packet(player) then return end

	local encoded = protocol.code({
		action = "voice",
		id = player.id,
		audio = audio,
	})
	local range_sq = voice_codec.RANGE * voice_codec.RANGE
	for other_peer, other in pairs(server.player) do
		if other_peer ~= peer and other.initialized and other.peer
			and other.hp and other.hp > 0 and other.x and other.y then
			local dx = other.x - player.x
			local dy = other.y - player.y
			if dx * dx + dy * dy <= range_sq then
				other_peer:send(encoded)
			end
		end
	end
end

--- Applies authoritative damage to a server entity, spawning loot and
--- removing it when its HP reaches 0.
local function damage_entity(entity, amount)
	if not entity or not entity.hp or amount <= 0 then return end
	entity.hp = entity.hp - amount
	if entity.hp <= 0 then
		if entity.type == "snowman" then
			spawn_entity({ type = "item", item = "apple", x = entity.x, y = entity.y })
		elseif entity.type == "boss" then
			-- Boss loot: apples, sticks and a pumpkin.
			for _ = 1, 4 do
				spawn_entity({
					type = "item", item = "apple",
					x = entity.x + math.random(-48, 48),
					y = entity.y + math.random(-48, 48),
				})
			end
			for _ = 1, 2 do
				spawn_entity({
					type = "item", item = "stick",
					x = entity.x + math.random(-48, 48),
					y = entity.y + math.random(-48, 48),
				})
			end
			spawn_entity({ type = "item", item = "pumpkin", x = entity.x, y = entity.y })
		end
		remove_entity(entity.id)
	else
		broadcast_entity(entity)
	end
end

local function apply_entity_damage(peer, data)
	local player = server.player[peer]
	local entity = server.entities[tonumber(data.entity_id)]
	local amount = math.min(10, math.max(0, tonumber(data.amount) or 0))
	if not player or not player.initialized or not entity or not entity.hp or amount == 0 then return end
	local dx, dy = player.x - entity.x, player.y - entity.y
	if dx * dx + dy * dy > 100 * 100 then return end

	damage_entity(entity, amount)
end

--- Returns the ground and prop block definitions at a world position.
local function hazard_defs_at(x, y)
	local ix, iy = math.floor(x / TILE_SIZE), math.floor(y / TILE_SIZE)
	local ground, _, prop = get_tile(ix, iy)
	return block_definitions[ground], prop and block_definitions[prop]
end

local function simulate_entity(entity, dt)
	if entity.type == "snowman" or entity.type == "chicken" or entity.type == "fish" then
		wander(entity, dt)
		if entity.type == "snowman" then
			entity.timer = entity.timer + dt
			if entity.timer >= 1000 / 60 then
				local target = nearest_player(entity.x, entity.y)
				if target then
					spawn_entity({ type = "snowball", x = entity.x, y = entity.y, target_id = target.id })
				end
				entity.timer = 0
			end
		end
	elseif entity.type == "snowball" then
		local target
		for _, player in pairs(server.player) do
			if player.id == entity.target_id then target = player; break end
		end
		if not target or not target.initialized then
			target = nearest_player(entity.x, entity.y)
			entity.target_id = target and target.id
		end
		if not target then remove_entity(entity.id); return end
		if not entity.vx then
			local dx, dy = target.x - entity.x, target.y - entity.y
			local distance = math.sqrt(dx * dx + dy * dy)
			if distance > 0 then entity.vx, entity.vy = dx / distance * 60, dy / distance * 60 end
		end
		entity.x = entity.x + (entity.vx or 0) * dt
		entity.y = entity.y + (entity.vy or 0) * dt
		local dx, dy = target.x - entity.x, target.y - entity.y
		if dx * dx + dy * dy < 32 * 32 then
			damage_player(target, 25)
			remove_entity(entity.id)
		elseif dx * dx + dy * dy > 3000 * 3000 then
			remove_entity(entity.id)
		end
	elseif entity.type == "run" then
		entity.timer = entity.timer + dt
		local target, distance = nearest_player(entity.x, entity.y)
		if target and distance and distance < 300 then
			if distance < 30 and entity.timer >= 100 / 60 then
				damage_player(target, 1)
				entity.timer = 0
			else
				move_towards(entity, target.x, target.y, 300, dt)
			end
		else
			wander(entity, dt)
		end
	elseif entity.type == "boss" then
		local definition = entity_definitions.boss or {}
		entity.touch_timer = (entity.touch_timer or 0) + dt
		entity.attack_timer = (entity.attack_timer or 0) + dt
		local target, distance = nearest_player(entity.x, entity.y)
		if target and distance then
			local ratio = entity.maxhp > 0 and entity.hp / entity.maxhp or 0
			local phase = ratio <= 0.35 and 2 or (ratio <= 0.65 and 1 or 0)
			local speed = (definition.speed or 85) + phase * 25
			if distance > 64 and distance < 1400 then
				move_towards(entity, target.x, target.y, speed, dt)
			end
			if distance < 68 and entity.touch_timer >= (definition.touch_cooldown or 1.1) then
				damage_player(target, definition.touch_damage or 15)
				entity.touch_timer = 0
			end
			local interval = (definition.volley_interval or 2.8) - phase * 0.5
			if distance < 900 and entity.attack_timer >= interval then
				entity.attack_timer = 0
				local count = 2 + phase
				for i = 1, count do
					local angle = ((i - 1) / count) * math.pi * 2
					spawn_entity({
						type = "snowball",
						x = entity.x + math.cos(angle) * 40,
						y = entity.y + math.sin(angle) * 40,
						target_id = target.id,
					})
				end
			end
			if phase >= 1 and not entity.summoned_phase1 then
				entity.summoned_phase1 = true
				for i = -1, 1, 2 do
					spawn_entity({ type = "snowman", x = entity.x + i * 80, y = entity.y })
				end
			end
			if phase >= 2 and not entity.summoned_phase2 then
				entity.summoned_phase2 = true
				for i = -1, 1, 2 do
					spawn_entity({ type = "snowman", x = entity.x, y = entity.y + i * 80 })
				end
			end
		end
	elseif entity.type == "ball" then
		entity.x = entity.x + 60 * dt
		entity.rotation = entity.rotation + 2 * dt
	elseif entity.type == "item" then
		if (entity.pickup_delay or 0) > 0 then
			-- Dropped by a player: leave it on the ground briefly.
			entity.pickup_delay = math.max(0, entity.pickup_delay - dt)
		else
			local target, distance = nearest_player(entity.x, entity.y)
			if target and distance and distance < 50 then
				target.peer:send(protocol.code({
					action = "pickup",
					item = entity.item,
					count = entity.count or 1,
				}))
				remove_entity(entity.id)
			end
		end
	end
end

--- Advances planted crops through their growth stages. Crop timers live on
--- `map_edits[key].prop_age`; each stage change is broadcast as a map_tile.
local function grow_crops(dt)
	if not dt or dt <= 0 then return end
	for key, edit in pairs(server.map_edits) do
		local prop_name = edit.prop
		local definition = type(prop_name) == "string" and block_definitions[prop_name]
		local crop = definition and definition.crop and crops[definition.crop]
		if crop and definition.crop_stage and definition.crop_stage < #crop.stages then
			local age = (edit.prop_age or 0) + dt
			local stage = definition.crop_stage
			while stage < #crop.stages do
				local interval = (crop.stage_times and crop.stage_times[stage])
					or crop.stage_time or 5
				if interval <= 0 then interval = 0.001 end
				if age < interval then break end
				age = age - interval
				stage = stage + 1
			end
			if stage ~= definition.crop_stage then
				local next_name = crop.stages[stage]
				edit.prop = next_name
				edit.prop_rotation = 0
				local next_def = block_definitions[next_name]
				edit.prop_hp = next_def and next_def.hp or nil
				local ix, iy = tostring(key):match("^(-?%d+),(-?%d+)$")
				if ix then
					broadcast({
						action = "map_tile", ix = tonumber(ix), iy = tonumber(iy),
						layer = "prop", block = next_name, rotation = 0,
					})
				end
			end
			if stage >= #crop.stages then edit.prop_age = nil else edit.prop_age = age end
		end
	end
end

local function simulate(dt)
	local delta = math.max(0, math.min(tonumber(dt) or 1 / 60, 0.25))
	server.clock = (server.clock or 0) + delta
	grow_crops(delta)
	local ids = {}
	for id in pairs(server.entities) do ids[#ids + 1] = id end
	for _, id in ipairs(ids) do
		local entity = server.entities[id]
		if entity then
			simulate_entity(entity, delta)
			if server.entities[id] and entity.hp then
				local ground_def, prop_def = hazard_defs_at(entity.x, entity.y)
				hazards.tick(entity, delta, ground_def, prop_def, function(amount)
					damage_entity(entity, amount)
				end)
			end
		end
	end

	-- Contact hazards hurt players standing on cactus blocks, cactus floors
	-- or wild cacti. damage_player() sends the authoritative player_damage.
	for _, player in pairs(server.player) do
		if player.initialized and player.hp and player.hp > 0
			and player.x and player.y then
			local ground_def, prop_def = hazard_defs_at(player.x, player.y)
			hazards.tick(player, delta, ground_def, prop_def, function(amount)
				damage_player(player, amount)
			end)
		end
	end

	-- Natural spawning: keep mobs around connected players and remove the
	-- ones left far behind as the group travels across the world.
	local stale = {}
	for id, entity in pairs(server.entities) do
		if entity.natural then
			local _, distance = nearest_player(entity.x, entity.y)
			if not distance or distance > 4000 then stale[#stale + 1] = id end
		end
	end
	for _, id in ipairs(stale) do remove_entity(id) end

	local count = 0
	for _, entity in pairs(server.entities) do
		if entity.natural then count = count + 1 end
	end
	local players = {}
	for _, player in pairs(server.player) do
		if player.initialized and player.hp and player.hp > 0 then
			players[#players + 1] = player
		end
	end
	if #players > 0 then
		local center = players[math.random(#players)]
		spawning.update(delta, server.seed, center.x, center.y, count, function(args)
			args.natural = true
			spawn_entity(args)
		end)
		falling_apples.update(delta, center.x, center.y, function(ix, iy)
			local _, _, prop = get_tile(ix, iy)
			return prop
		end, function(args)
			spawn_entity(args)
		end)
	end

	server.snapshot_timer = server.snapshot_timer + delta
	if server.snapshot_timer >= 1 / 20 then
		server.snapshot_timer = 0
		for _, entity in pairs(server.entities) do broadcast_entity(entity) end
	end
end

--- Best-effort local LAN IPv4 address, or nil when detection fails.
local function detect_local_ip()
	if transport.local_ip then
		local ok, ip = pcall(transport.local_ip)
		if ok and ip and ip ~= "" then return ip end
	end
	return nil
end

--- Starts the server. Use 127.0.0.1 for local-only play; nil, "*",
--- "0.0.0.0" or "::" listen on every interface, IPv4 and IPv6.
--- Pass port 0 to let the OS pick a random free port (stored in `server.port`).
---@param seed number|string
---@param address string|nil
---@param port number|nil defaults to 9111
---@return boolean
function server.start(seed, address, port)
	server.stop()
	port = tonumber(port) or PORT
	local host, err = transport.listen(address, port)
	if not host then
		print("server: could not bind " .. tostring(address or "*") .. " port " .. tostring(port) .. ": " .. tostring(err))
		return false
	end

	server.host = host
	server.address = host.address
	server.local_ip = detect_local_ip() or server.local_ip or "127.0.0.1"
	local bound_port = tonumber(host.port)
	if not bound_port or bound_port == 0 then
		bound_port = (port ~= 0 and port) or PORT
	end
	server.port = bound_port
	server.is_lan = host.address ~= nil
		and host.address ~= "127.0.0.1" and host.address ~= "::1"
	server.seed = worldgen.normalize_seed(seed ~= nil and seed or 123)
	server.entities = {}
	server.next_entity_id = 0
	server.snapshot_timer = 0
	server.clock = 0
	server.map_edits = {}
	server.sent_tiles = {}
	spawning.reset()
	falling_apples.reset()
	return true
end

--- Polls connections and advances the authoritative entity simulation.
function server.update(timeout, dt)
	local host = server.host
	if not host then return end

	local event = host:service(timeout or 0)
	while event do
		if event.type == "connect" then
			server.next_player_id = server.next_player_id + 1
			server.player[event.peer] = {
				id = server.next_player_id,
				peer = event.peer,
				username = "player",
				x = 0,
				y = 0,
				rotation = 0,
				item = nil,
				hp = 100,
				maxhp = 100,
				initialized = false,
			}
			server.sent_tiles[event.peer] = {}
			event.peer:send(protocol.code({
				type = "welcome",
				id = server.next_player_id,
				seed = server.seed,
			}))
			for _, entity in pairs(server.entities) do
				event.peer:send(protocol.code({
					action = "entity_state",
					entity_id = entity.id,
					entity_type = entity.type,
					item = entity.item,
					count = entity.count,
					x = entity.x,
					y = entity.y,
					hp = entity.hp,
					maxhp = entity.maxhp,
					rotation = entity.rotation,
				}))
			end
		elseif event.type == "receive" then
			local data = protocol.decode(event.data)
			local player = server.player[event.peer]
			if data.action == "spawn" and player then
				local x, y = tonumber(data.x), tonumber(data.y)
				if x and y and math.abs(x - player.x) <= 1200 and math.abs(y - player.y) <= 1200 then
					spawn_entity({
						type = data.entity_type,
						item = data.item,
						x = x,
						y = y,
						rotation = data.rotation,
						count = data.count,
						pickup_delay = data.pickup_delay,
					})
				end
			elseif data.action == "place_block" then
				place_block(event.peer, data)
			elseif data.action == "remove_prop" then
				remove_prop(event.peer, data)
			elseif data.action == "pickup_prop" then
				pickup_prop(event.peer, data)
			elseif data.action == "harvest_prop" then
				harvest_prop(event.peer, data)
			elseif data.action == "plant_crop" then
				plant_crop(event.peer, data)
			elseif data.action == "harvest_crop" then
				harvest_crop(event.peer, data)
			elseif data.action == "damage_prop" then
				damage_prop(event.peer, data)
			elseif data.action == "damage" then
				apply_entity_damage(event.peer, data)
			elseif data.action == "damage_player" then
				apply_player_damage(event.peer, data)
			elseif data.action == "heal" then
				heal_player(event.peer, data)
			elseif data.action == "teleport" then
				teleport_player(event.peer, data)
			elseif data.action == "voice" then
				relay_voice(event.peer, data)
			elseif player then
				local x, y = tonumber(data.x), tonumber(data.y)
				if x and y then
					if not player.initialized then
						player.username = unique_username(data.username or player.username, event.peer)
						event.peer:send(protocol.code({
							type = "identity",
							username = player.username,
						}))
						for peer, other in pairs(server.player) do
							if peer ~= event.peer and other.initialized then
								send_player(event.peer, other)
							end
						end
						player.initialized = true
					end

					player.x, player.y = x, y
					local rotation = tonumber(data.rotation)
					if rotation and rotation == rotation
						and rotation > -1e6 and rotation < 1e6 then
						-- Normalise to [-pi, pi] without math.atan2 (removed in
						-- recent Lua versions, used by the standalone server).
						rotation = rotation % (2 * math.pi)
						if rotation > math.pi then rotation = rotation - 2 * math.pi end
						player.rotation = rotation
					end
					if data.item ~= nil then
						local item_name = tostring(data.item)
						if item_definitions[item_name] then
							player.item = item_name
						else
							player.item = nil
						end
					end
					local maxhp = tonumber(data.maxhp)
					if maxhp and maxhp > 0 then player.maxhp = maxhp end
					-- Server owns damage: accept only decreases from move packets,
					-- so stale reports cannot undo PvP/environment damage. Heals
					-- use the explicit `heal` action instead.
					local hp = tonumber(data.hp)
					if hp and hp < player.hp then player.hp = math.max(0, hp) end
					broadcast({
						type = "player",
						id = player.id,
						username = player.username,
						x = x,
						y = y,
						rotation = player.rotation or 0,
						item = player.item or "-",
						hp = player.hp,
						maxhp = player.maxhp,
					}, event.peer)
					sync_map(event.peer, player, data.radius_x, data.radius_y)
				end
			end
		elseif event.type == "disconnect" then
			local player = server.player[event.peer]
			if player then broadcast({ type = "leave", id = player.id }, event.peer) end
			server.player[event.peer] = nil
			server.sent_tiles[event.peer] = nil
		end
		event = host:service(0)
	end
	simulate(dt or ((timeout or 0) / 1000))
end

--- Stops the server and releases its listening port.
function server.stop()
	if server.host then server.host:destroy() end
	server.host = nil
	server.port = nil
	server.address = nil
	server.local_ip = nil
	server.is_lan = false
	server.player = {}
	server.entities = {}
	server.next_player_id = 0
	server.next_entity_id = 0
	server.snapshot_timer = 0
	server.clock = 0
	server.map_edits = {}
	server.sent_tiles = {}
end

--- Reopens the running localhost server on every interface (IPv4 + IPv6) so
--- other players on the LAN can join. World state (seed, entities, map edits)
--- is preserved, but all connections are dropped: callers must reconnect
--- their local client to `server.port`.
---@return boolean ok
---@return number|string port_or_err
function server.open_to_lan()
	if not server.host then return false, "server not running" end
	if server.is_lan then return true, server.port or PORT end

	local port = server.port or PORT
	local seed = server.seed
	local entities = server.entities
	local next_entity_id = server.next_entity_id
	local map_edits = server.map_edits
	local next_player_id = server.next_player_id
	local snapshot_timer = server.snapshot_timer

	-- Close the localhost-only listener but keep the world tables intact.
	server.host:destroy()
	server.host = nil
	server.player = {}
	server.sent_tiles = {}

	local host, err = transport.listen("*", port)
	if not host then
		-- The previous port may still be in use; any random free port works
		-- because the command reports the final port to the players.
		host, err = transport.listen("*", 0)
	end
	if not host then
		-- Keep the local game alive with a localhost-only fallback.
		local restore = transport.listen("127.0.0.1", port)
			or transport.listen("127.0.0.1", 0)
		if restore then
			server.host = restore
			server.port = tonumber(restore.port) or port
			server.address = restore.address
			server.is_lan = false
		end
		return false, err
	end

	server.host = host
	server.port = tonumber(host.port) or port
	server.address = host.address
	server.local_ip = detect_local_ip() or server.local_ip or "127.0.0.1"
	server.is_lan = true
	server.seed = seed
	server.entities = entities
	server.next_entity_id = next_entity_id
	server.map_edits = map_edits
	server.next_player_id = next_player_id
	server.snapshot_timer = snapshot_timer
	server.sent_tiles = {}
	return true, server.port
end

-- Running this file directly still starts the standalone LAN server.
if standalone then
	local channel
	local commands = {}
	if not jit then
		local lanes = require("lanes")
		local command = require("src.data.command")
		channel = lanes.channel()
		local reader = lanes.gen("*", function(ch)
			while true do
				local line = io.read()
				if not line then ch:push(nil); break end
				ch:push(line)
			end
		end)
		reader(channel)
		commands = command
	end

	assert(server.start(123, "*"), "server failed to start")
	print(string.format("server listening on %s:%d (IPv4 + IPv6)", server.local_ip or "127.0.0.1", server.port or PORT))
	print("seed = 123")
	while true do
		server.update(100, 0.1)
		if channel then
			local input = channel:demand(0)
			if input and commands[input] then commands[input].run() end
		end
	end
end

return server