--[[
    transport.lua — small TCP transport over LuaSocket (replaces ENet).

    Supports IPv4 and IPv6. A server listening on "0.0.0.0", "::", "*" or nil
    opens a dual-stack socket so both IPv4 and IPv6 clients can connect.

    The API mirrors the subset of ENet used by the game:
        local host = transport.listen(address, port)      -- server
        local host = transport.connect(address, port)     -- client (host.peer)
        local event = host:service(timeout_ms)            -- {type, peer, data}
        peer:send(string)
        host:destroy()

    Event types: "connect", "receive", "disconnect".
    Messages are framed with a 4-byte big-endian length prefix; delivery is
    reliable and ordered (TCP).
]]

--[[
	transport.lua — small TCP transport over LuaSocket (replaces ENet).

	Supports IPv4 and IPv6. A server listening on "0.0.0.0", "::", "*" or nil
	opens a dual-stack socket so both IPv4 and IPv6 clients can connect.

	The API mirrors the subset of ENet used by the game:
		local host = transport.listen(address, port)      -- server
		local host = transport.connect(address, port)     -- client (host.peer)
		local event = host:service(timeout_ms)            -- {type, peer, data}
		peer:send(string)
		host:destroy()

	Event types: "connect", "receive", "disconnect".
	Messages are framed with a 4-byte big-endian length prefix; delivery is
	reliable and ordered (TCP).
]]

local home = os.getenv("HOME") or os.getenv("USERPROFILE")
if home then
	local luarocks = home .. "/.luarocks"
	package.path = package.path
		.. ";" .. luarocks .. "/share/lua/5.1/?.lua"
		.. ";" .. luarocks .. "/share/lua/5.1/?/init.lua"
	package.cpath = package.cpath
		.. ";" .. luarocks .. "/lib/lua/5.1/?.so"
		.. ";" .. luarocks .. "/lib/lua/5.1/?.dll"
		.. ";" .. luarocks .. "/lib/lua/5.1/?.dylib"
end

local ok, socket = pcall(require, "socket")
if not ok then
	error("LuaSocket not found. Install it with: luarocks --lua-version=5.1 --local install luasocket", 2)
end

local transport = {}

local MAX_FRAME = 16 * 1024 * 1024
local CONNECT_TIMEOUT = 5
local RECV_CHUNK = 65536

local function encode_length(n)
	return string.char(
		math.floor(n / 16777216) % 256,
		math.floor(n / 65536) % 256,
		math.floor(n / 256) % 256,
		n % 256)
end

local function decode_length(s, i)
	local a, b, c, d = s:byte(i, i + 3)
	return ((a * 256 + b) * 256 + c) * 256 + d
end

--- True for a usable non-loopback IPv4 address.
local function is_lan_ipv4(ip)
	if type(ip) ~= "string" then return false end
	if not ip:match("^%d+%.%d+%.%d+%.%d+$") then return false end
	return not ip:match("^127%.") and ip ~= "0.0.0.0"
end

--- Best-effort local LAN IP address of this machine (IPv4).
--- Probes the OS routing table with connected UDP sockets (no packet is
--- sent), then falls back to resolving the hostname. Returns nil if unknown.
---@return string|nil
function transport.local_ip()
	local function probe(host, port)
		local udp_ctor = socket.udp4 or socket.udp
		if not udp_ctor then return nil end
		local ok, udp = pcall(udp_ctor)
		if not ok or not udp then return nil end
		local ip
		pcall(function()
			local connected, err = udp:setpeername(host, port)
			if connected == nil and err then return end
			if connected == false then return end
			local addr = udp:getsockname()
			if is_lan_ipv4(addr) then ip = addr end
		end)
		pcall(udp.close, udp)
		return ip
	end

	-- Public/private probe targets: the route chosen reveals our LAN address.
	for _, target in ipairs({
		{ "8.8.8.8", 53 },
		{ "1.1.1.1", 53 },
		{ "192.168.1.1", 80 },
		{ "192.168.0.1", 80 },
		{ "10.0.0.1", 80 },
		{ "172.16.0.1", 80 },
	}) do
		local ip = probe(target[1], target[2])
		if ip then return ip end
	end

	-- Fallback: resolve this machine's hostname.
	if socket.dns and socket.dns.gethostname then
		local ok_host, hostname = pcall(socket.dns.gethostname)
		if ok_host and hostname then
			if socket.dns.getaddrinfo then
				local ok_info, infos = pcall(socket.dns.getaddrinfo, hostname)
				if ok_info and type(infos) == "table" then
					for _, info in ipairs(infos) do
						local addr = type(info) == "table" and (info.addr or info[1])
						if is_lan_ipv4(addr) then return addr end
					end
				end
			end
			if socket.dns.toip then
				local ok_ip, ip = pcall(socket.dns.toip, hostname)
				if ok_ip and is_lan_ipv4(ip) then return ip end
			end
		end
	end

	return nil
end

--- Splits "host", "host:port", "[v6]", "[v6]:port" or a bare IPv6 literal.
function transport.parse_address(text, default_port)
	text = tostring(text or ""):match("^%s*(.-)%s*$")
	local host, port = text:match("^%[(.-)%]:?(%d*)$")
	if not host then
		local _, colons = text:gsub(":", "")
		if colons == 1 then
			host, port = text:match("^(.-):(%d*)$")
		else
			host = text
		end
	end
	if host == "" then host = "127.0.0.1" end
	return host, tonumber(port) or default_port
end

--- Resolves a host name to a list of { family = "inet"|"inet6", addr = ip }.
local function resolve(host)
	local list = socket.dns.getaddrinfo(host)
	if not list or #list == 0 then return nil, "could not resolve " .. tostring(host) end
	-- Remove duplicates (getaddrinfo returns one entry per socket type).
	local seen, result = {}, {}
	for _, entry in ipairs(list) do
		if not seen[entry.addr] then
			seen[entry.addr] = true
			result[#result + 1] = entry
		end
	end
	return result
end

local function new_tcp(family)
	if family == "inet6" then return socket.tcp6() end
	return (socket.tcp4 or socket.tcp)()
end

------------------------------------------------------------------------------
-- Peer
------------------------------------------------------------------------------

local Peer = {}
Peer.__index = Peer

local function new_peer(host, sock)
	sock:settimeout(0)
	pcall(sock.setoption, sock, "tcp-nodelay", true)
	return setmetatable({
		host = host,
		sock = sock,
		inbuf = "",
		out = {},
		state = "connected",
	}, Peer)
end

function Peer:send(data)
	if self.state == "closed" then return false end
	data = tostring(data)
	self.out[#self.out + 1] = encode_length(#data)
	self.out[#self.out + 1] = data
	if self.state == "connected" then self:flush() end
	return true
end

function Peer:flush()
	if self.state ~= "connected" or #self.out == 0 then return end
	local data = table.concat(self.out)
	local sent, err, partial = self.sock:send(data)
	if sent then
		self.out = {}
	elseif err == "timeout" then
		self.out = { data:sub((partial or 0) + 1) }
	else
		self:close(err)
	end
end

function Peer:has_pending()
	return #self.out > 0
end

function Peer:receive()
	local chunk, err, partial = self.sock:receive(RECV_CHUNK)
	chunk = chunk or partial
	if chunk and #chunk > 0 then self.inbuf = self.inbuf .. chunk end

	local pos = 1
	while #self.inbuf - pos + 1 >= 4 do
		local len = decode_length(self.inbuf, pos)
		if len > MAX_FRAME then
			self:close("frame too large")
			return
		end
		if #self.inbuf - pos + 1 < 4 + len then break end
		self.host:push({ type = "receive", peer = self, data = self.inbuf:sub(pos + 4, pos + 3 + len) })
		pos = pos + 4 + len
	end
	if pos > 1 then self.inbuf = self.inbuf:sub(pos) end

	if err and err ~= "timeout" then self:close(err) end
end

function Peer:close(reason)
	if self.state == "closed" then return end
	local was_connected = self.state == "connected"
	self.state = "closed"
	if self.sock then pcall(self.sock.close, self.sock) end
	self.host:remove_peer(self)
	if was_connected or self.host.is_client then
		self.host:push({ type = "disconnect", peer = self, data = reason })
	end
end

function Peer:disconnect()
	self:flush()
	self:close("local disconnect")
end

function Peer:__tostring()
	local ip, port = self.sock:getpeername()
	return tostring(ip) .. ":" .. tostring(port)
end

------------------------------------------------------------------------------
-- Host
------------------------------------------------------------------------------

local Host = {}
Host.__index = Host

local function new_host()
	return setmetatable({ peers = {}, events = {}, head = 1 }, Host)
end

function Host:push(event)
	self.events[#self.events + 1] = event
end

function Host:pop()
	local event = self.events[self.head]
	if not event then return nil end
	self.events[self.head] = nil
	self.head = self.head + 1
	if self.head > #self.events and not self.events[self.head] then
		self.events, self.head = {}, 1
	end
	return event
end

function Host:remove_peer(peer)
	for i = #self.peers, 1, -1 do
		if self.peers[i] == peer then table.remove(self.peers, i) end
	end
end

-- Client side: tries the next resolved address after a failure.
function Host:start_connect()
	local peer = self.peer
	while self.next_address <= #self.addresses do
		local entry = self.addresses[self.next_address]
		self.next_address = self.next_address + 1
		local sock = new_tcp(entry.family)
		if sock then
			sock:settimeout(0)
			peer.sock = sock
			peer.target = entry
			peer.deadline = socket.gettime() + CONNECT_TIMEOUT
			local ok, err = sock:connect(entry.addr, self.port)
			if ok or err == "already connected" then
				self:finish_connect()
				return
			elseif err == "timeout" or (err and err:find("progress")) then
				peer.state = "connecting"
				return
			end
			sock:close()
		end
	end
	peer.state = "connecting"
	peer:close("could not connect")
end

function Host:finish_connect()
	local peer = self.peer
	peer.state = "connected"
	pcall(peer.sock.setoption, peer.sock, "tcp-nodelay", true)
	self:push({ type = "connect", peer = peer })
	peer:flush()
end

function Host:check_connect(writable)
	local peer = self.peer
	if writable then
		local ok, err = peer.sock:connect(peer.target.addr, self.port)
		if ok or err == "already connected" then
			self:finish_connect()
			return
		elseif err == "timeout" or (err and err:find("progress")) then
			if socket.gettime() < peer.deadline then return end
		end
	elseif socket.gettime() < peer.deadline then
		return
	end
	peer.sock:close()
	self:start_connect()
end

--- Polls sockets. Returns the next event, or nil. timeout is in milliseconds
--- and only applies when no event is already queued.
function Host:service(timeout)
	local event = self:pop()
	if event then return event end
	if self.destroyed then return nil end

	local readers, writers = {}, {}
	if self.listener then readers[#readers + 1] = self.listener end
	for _, peer in ipairs(self.peers) do
		if peer.state == "connected" then
			readers[#readers + 1] = peer.sock
			if peer:has_pending() then writers[#writers + 1] = peer.sock end
		elseif peer.state == "connecting" then
			writers[#writers + 1] = peer.sock
		end
	end

	local wait = math.max(0, (tonumber(timeout) or 0) / 1000)
	if #readers == 0 and #writers == 0 then return nil end
	local readable, writable = socket.select(readers, writers, wait)

	if self.listener and readable[self.listener] then
		while true do
			local client = self.listener:accept()
			if not client then break end
			local peer = new_peer(self, client)
			self.peers[#self.peers + 1] = peer
			self:push({ type = "connect", peer = peer })
		end
	end

	-- Copy: peers may be removed while iterating.
	local peers = {}
	for i, peer in ipairs(self.peers) do peers[i] = peer end
	for _, peer in ipairs(peers) do
		if peer.state == "connecting" then
			self:check_connect(writable[peer.sock] ~= nil)
		elseif peer.state == "connected" then
			if readable[peer.sock] then peer:receive() end
			if peer.state == "connected" and writable[peer.sock] then peer:flush() end
		end
	end

	return self:pop()
end

function Host:destroy()
	if self.destroyed then return end
	self.destroyed = true
	for _, peer in ipairs(self.peers) do
		if peer.state == "connected" then pcall(peer.flush, peer) end
		peer.state = "closed"
		pcall(peer.sock.close, peer.sock)
	end
	self.peers = {}
	if self.listener then self.listener:close() end
	self.listener = nil
end

------------------------------------------------------------------------------
-- Constructors
------------------------------------------------------------------------------

local function try_listen(family, addr, port)
	local sock, err = new_tcp(family)
	if not sock then return nil, err end
	sock:setoption("reuseaddr", true)
	if family == "inet6" and (addr == "::" or addr == "*") then
		-- Dual stack: also accept IPv4 clients (as ::ffff:a.b.c.d).
		pcall(sock.setoption, sock, "ipv6-v6only", false)
	end
	local ok
	ok, err = sock:bind(addr, port)
	if ok then ok, err = sock:listen(32) end
	if not ok then
		sock:close()
		return nil, err
	end
	-- Port 0 asks the OS for a free random port; read back the real one.
	local bound_port = port
	if port == 0 then
		local got, _, actual = pcall(sock.getsockname, sock)
		if got then bound_port = tonumber(actual) or port end
	end
	sock:settimeout(0)
	return sock, bound_port
end

--- Opens a listening host. nil/"*"/"0.0.0.0"/"::" listen on every interface
--- (IPv6 + IPv4 when the system allows it). Port 0 picks a random free port;
--- the actual port is stored in `host.port`.
function transport.listen(address, port)
	local host_name, listen_port = transport.parse_address(address or "*", port)
	local candidates
	if host_name == "*" or host_name == "0.0.0.0" or host_name == "::" then
		candidates = { { family = "inet6", addr = "::" }, { family = "inet", addr = "0.0.0.0" } }
	else
		local err
		candidates, err = resolve(host_name)
		if not candidates then return nil, err end
	end

	local last_err
	for _, entry in ipairs(candidates) do
		local sock, actual_port = try_listen(entry.family, entry.addr, listen_port)
		if sock then
			local host = new_host()
			host.listener = sock
			host.address = entry.addr
			host.port = actual_port or listen_port
			return host
		end
		last_err = actual_port
	end
	return nil, last_err
end

--- Starts a non-blocking connection. The returned host exposes host.peer and
--- emits "connect" (or "disconnect" on failure) from service().
function transport.connect(address, port)
	local host_name, connect_port = transport.parse_address(address, port)
	local host = new_host()
	host.is_client = true
	host.port = connect_port
	host.peer = setmetatable({ host = host, inbuf = "", out = {}, state = "connecting" }, Peer)
	host.peers[1] = host.peer

	local addresses, err = resolve(host_name)
	host.addresses = addresses or {}
	host.next_address = 1
	if not addresses then
		host.peer:close(err)
		return host
	end
	host:start_connect()
	return host
end

return transport
