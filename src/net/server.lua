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
local worldgen = require("src.core.worldgen")
local TILE_SIZE = 64

local server = {
	player = {},
	entities = {},
	next_player_id = 0,
	next_entity_id = 0,
	snapshot_timer = 0,
	map_edits = {},
	sent_tiles = {},
}

local function send_player(peer, player)
	peer:send(protocol.code({
		type = "player",
		id = player.id,
		username = player.username,
		x = player.x,
		y = player.y,
	}))
end

local function broadcast(packet, except_peer)
	local encoded = protocol.code(packet)
	for peer in pairs(server.player) do
		if peer ~= except_peer then peer:send(encoded) end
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
	return ground, ground_rotation, prop, prop_rotation
end

local function send_tile_batch(peer, tiles)
	if #tiles == 0 then return end
	local records = {}
	for i, tile in ipairs(tiles) do
		-- ix,iy,layer,block,rotation
		records[i] = table.concat({ tile.ix, tile.iy, tile.layer, tile.block, tile.rotation }, ",")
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
				local block, rotation, prop, prop_rotation = get_tile(ix, iy)
				batch[#batch + 1] = { ix = ix, iy = iy, layer = "block", block = block, rotation = rotation }
				if prop then
					batch[#batch + 1] = { ix = ix, iy = iy, layer = "prop", block = prop, rotation = prop_rotation }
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

	local rotation = block.rotatable and (math.floor(tonumber(data.rotation) or 0) % 4) or 0
	local layer = data.layer or block.layer or "block"
	if layer ~= "prop" then layer = "block" end
	local key = tile_key(ix, iy)
	local edit = server.map_edits[key] or {}
	if layer == "prop" then
		edit.prop = block_name
		edit.prop_rotation = rotation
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
	server.map_edits[key] = edit
	broadcast({ action = "prop_remove", ix = ix, iy = iy })
end

local function broadcast_entity(entity)
	broadcast({
		action = "entity_state",
		entity_id = entity.id,
		entity_type = entity.type,
		item = entity.item,
		x = entity.x,
		y = entity.y,
		hp = entity.hp,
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

	server.next_entity_id = server.next_entity_id + 1
	local entity = {
		id = server.next_entity_id,
		type = args.type,
		item = args.item,
		x = x,
		y = y,
		hp = definition.hp,
		rotation = tonumber(args.rotation) or 0,
		timer = 0,
		goal_timer = 0,
		target_id = tonumber(args.target_id),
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
		entity.x = entity.x + dx / distance * step
		entity.y = entity.y + dy / distance * step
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

local function damage_player(player, amount)
	if player then player.peer:send(protocol.code({ action = "player_damage", amount = amount })) end
end

local function apply_entity_damage(peer, data)
	local player = server.player[peer]
	local entity = server.entities[tonumber(data.entity_id)]
	local amount = math.min(10, math.max(0, tonumber(data.amount) or 0))
	if not player or not player.initialized or not entity or not entity.hp or amount == 0 then return end
	local dx, dy = player.x - entity.x, player.y - entity.y
	if dx * dx + dy * dy > 100 * 100 then return end

	entity.hp = entity.hp - amount
	if entity.hp <= 0 then
		if entity.type == "snowman" then
			spawn_entity({ type = "item", item = "apple", x = entity.x, y = entity.y })
		end
		remove_entity(entity.id)
	else
		broadcast_entity(entity)
	end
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
	elseif entity.type == "ball" then
		entity.x = entity.x + 60 * dt
		entity.rotation = entity.rotation + 2 * dt
	elseif entity.type == "item" then
		local target, distance = nearest_player(entity.x, entity.y)
		if target and distance and distance < 50 then
			target.peer:send(protocol.code({ action = "pickup", item = entity.item }))
			remove_entity(entity.id)
		end
	end
end

local function simulate(dt)
	local delta = math.max(0, math.min(tonumber(dt) or 1 / 60, 0.25))
	local ids = {}
	for id in pairs(server.entities) do ids[#ids + 1] = id end
	for _, id in ipairs(ids) do
		local entity = server.entities[id]
		if entity then simulate_entity(entity, delta) end
	end

	server.snapshot_timer = server.snapshot_timer + delta
	if server.snapshot_timer >= 1 / 20 then
		server.snapshot_timer = 0
		for _, entity in pairs(server.entities) do broadcast_entity(entity) end
	end
end

--- Starts the server. Use 127.0.0.1 for local-only play; nil, "*",
--- "0.0.0.0" or "::" listen on every interface, IPv4 and IPv6.
function server.start(seed, address)
	server.stop()
	local host, err = transport.listen(address, PORT)
	if not host then
		print("server: could not bind " .. tostring(address or "*") .. " port " .. PORT .. ": " .. tostring(err))
		return false
	end

	server.host = host
	server.seed = tonumber(seed) or 123
	server.entities = {}
	server.next_entity_id = 0
	server.snapshot_timer = 0
	server.map_edits = {}
	server.sent_tiles = {}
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
					x = entity.x,
					y = entity.y,
					hp = entity.hp,
					rotation = entity.rotation,
				}))
			end
		elseif event.type == "receive" then
			local data = protocol.decode(event.data)
			local player = server.player[event.peer]
			if data.action == "spawn" and player then
				local x, y = tonumber(data.x), tonumber(data.y)
				if x and y and math.abs(x - player.x) <= 1200 and math.abs(y - player.y) <= 1200 then
					spawn_entity({ type = data.entity_type, item = data.item, x = x, y = y, rotation = data.rotation })
				end
			elseif data.action == "place_block" then
				place_block(event.peer, data)
			elseif data.action == "remove_prop" then
				remove_prop(event.peer, data)
			elseif data.action == "damage" then
				apply_entity_damage(event.peer, data)
			elseif player then
				local x, y = tonumber(data.x), tonumber(data.y)
				if x and y then
					local username = tostring(data.username or player.username):gsub("[%c]", ""):sub(1, 32)
					if username ~= "" then player.username = username end

					if not player.initialized then
						for peer, other in pairs(server.player) do
							if peer ~= event.peer and other.initialized then
								send_player(event.peer, other)
							end
						end
						player.initialized = true
					end

					player.x, player.y = x, y
					broadcast({ type = "player", id = player.id, username = player.username, x = x, y = y }, event.peer)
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
	server.player = {}
	server.entities = {}
	server.next_player_id = 0
	server.next_entity_id = 0
	server.snapshot_timer = 0
	server.map_edits = {}
	server.sent_tiles = {}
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
	print("server listening on [" .. server.host.address .. "]:" .. PORT .. " (IPv4 + IPv6)")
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