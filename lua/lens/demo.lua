local time = require("lens.core.logs.time")

local M = {}

---@type LensFileSource|nil
local source

local SERVICES = {
	gateway = { version = "2.14.1", hosts = 2, subnet = 1, logger = "gateway.access" },
	checkout = { version = "1.32.0", hosts = 3, subnet = 2, logger = "checkout.orders" },
	payments = { version = "4.2.3", hosts = 2, subnet = 3, logger = "payments.charges" },
	auth = { version = "3.0.7", hosts = 2, subnet = 4, logger = "auth.sessions" },
	catalog = { version = "1.9.12", hosts = 2, subnet = 5, logger = "catalog.search" },
	worker = { version = "0.18.4", hosts = 1, subnet = 6, logger = "worker.jobs" },
}

---@class LensDemoError
---@field status? integer
---@field type string
---@field message string
---@field stack string[]

---@class LensDemoRoute
---@field method? string
---@field path? string
---@field job? string
---@field hops string[]
---@field middle? string Logged by the services between the gateway and the last one
---@field warn_status? integer
---@field debug string[]
---@field info string[]
---@field warn string[]
---@field error LensDemoError

---@type LensDemoRoute[]
local ROUTES = {
	{
		method = "POST",
		path = "/api/checkout",
		hops = { "gateway", "checkout", "payments" },
		middle = "Order {order} created for {user}, {items} items, {amount} EUR",
		debug = { "Routing charge {charge} to stripe" },
		info = { "Charge {charge} succeeded, {amount} EUR with {card}" },
		warn = {
			"Charge {charge} needs 3-D Secure",
			"Provider slow, retrying charge {charge} (attempt {attempt} of 3)",
		},
		error = {
			status = 502,
			type = "PaymentProviderException",
			message = "Charge {charge} failed, provider returned 502",
			stack = {
				"com.shop.payments.PaymentProviderException: provider returned 502 for {charge}",
				"\tat com.shop.payments.StripeClient.charge(StripeClient.java:211)",
				"\tat com.shop.payments.ChargeService.create(ChargeService.java:74)",
				"\tat com.shop.payments.ChargeController.post(ChargeController.java:39)",
			},
		},
	},
	{
		method = "POST",
		path = "/api/cart/items",
		hops = { "gateway", "checkout" },
		debug = { "Cart {cart} loaded from redis in {duration}ms" },
		info = { "Added {sku} to cart {cart}, {items} items now" },
		warn = { "Stock low for {sku}, {stock} left", "Cart {cart} expired, starting a new one" },
		error = {
			status = 503,
			type = "InventoryLockError",
			message = "Could not reserve {sku} for cart {cart}, inventory lock timed out",
			stack = {
				"InventoryLockError: lock on {sku} timed out after 5000ms",
				"    at Inventory.reserve (/app/src/inventory.ts:88:11)",
				"    at CartService.add (/app/src/cart.ts:57:7)",
				"    at async addItem (/app/src/routes/cart.ts:24:5)",
			},
		},
	},
	{
		method = "POST",
		path = "/api/login",
		hops = { "gateway", "auth" },
		warn_status = 401,
		debug = { "Password check for {email} took {duration}ms" },
		info = { "{email} logged in from {client_ip}" },
		warn = { "Failed login for {email}, attempt {attempt} of 5" },
		error = {
			status = 500,
			type = "ErrUserStore",
			message = "Login failed for {email}, user store timed out",
			stack = {
				"context deadline exceeded",
				"auth/internal/store.(*Users).ByEmail",
				"\t/app/internal/store/users.go:41",
				"auth/internal/http.(*Handler).Login",
				"\t/app/internal/http/login.go:33",
			},
		},
	},
	{
		method = "POST",
		path = "/api/token/refresh",
		hops = { "gateway", "auth" },
		warn_status = 401,
		debug = { "Session {session} loaded for {user}" },
		info = { "Access token refreshed for {user}, expires in 900s" },
		warn = { "Refresh token reused by {user}, session {session} revoked" },
		error = {
			status = 401,
			type = "ErrTokenSignature",
			message = "Token rejected for {user}, invalid signature",
			stack = {
				"token: signature is invalid",
				"auth/internal/token.Verify",
				"\t/app/internal/token/jwt.go:58",
				"auth/internal/http.(*Handler).Refresh",
				"\t/app/internal/http/refresh.go:27",
			},
		},
	},
	{
		method = "GET",
		path = "/api/search",
		hops = { "gateway", "catalog" },
		debug = { 'Cache hit for search:"{search}"' },
		info = { 'Search "{search}" returned {count} products in {duration}ms' },
		warn = { 'Slow search "{search}", {duration}ms' },
		error = {
			status = 504,
			type = "QueryCanceled",
			message = 'Search "{search}" failed, statement timeout',
			stack = {
				"Traceback (most recent call last):",
				'  File "/app/catalog/search.py", line 64, in search',
				"    rows = await db.fetch(query, term)",
				'  File "/app/catalog/db.py", line 31, in fetch',
				"    raise QueryCanceled(error)",
				"QueryCanceled: canceling statement due to statement timeout",
			},
		},
	},
	{
		method = "GET",
		path = "/api/products",
		hops = { "gateway", "catalog" },
		debug = { "Cache hit for products:page:{page}" },
		info = { "Listed {count} products, page {page}" },
		warn = { "Cache miss for products:page:{page}, loading from postgres" },
		error = {
			status = 500,
			type = "TooManyConnectionsError",
			message = "Listing products failed, postgres pool exhausted",
			stack = {
				"Traceback (most recent call last):",
				'  File "/app/catalog/products.py", line 22, in list_products',
				"    async with pool.acquire() as conn:",
				"asyncpg.exceptions.TooManyConnectionsError: sorry, too many clients already",
			},
		},
	},
	{
		job = "send_receipt",
		hops = { "worker" },
		debug = { "Rendering receipt for {order}" },
		info = { "Receipt for {order} sent to {email}" },
		warn = { "SMTP slow, receipt for {order} retried (attempt {attempt} of 5)" },
		error = {
			type = "SMTPDataError",
			message = "Receipt for {order} not sent, SMTP 421 try again later",
			stack = {
				"Traceback (most recent call last):",
				'  File "/app/worker/receipts.py", line 37, in send',
				"    smtp.send_message(msg)",
				"smtplib.SMTPDataError: (421, b'4.7.0 Try again later')",
			},
		},
	},
	{
		job = "sync_inventory",
		hops = { "worker" },
		debug = { "Fetching stock page {page} from the warehouse" },
		info = { "Synced {count} SKUs from the warehouse in {duration}ms" },
		warn = { "Warehouse slow, page {page} took {duration}ms" },
		error = {
			type = "OperationalError",
			message = "Inventory sync stopped, postgres closed the connection",
			stack = {
				"Traceback (most recent call last):",
				'  File "/app/worker/inventory.py", line 112, in sync',
				"    await conn.executemany(UPSERT, rows)",
				"psycopg.OperationalError: server closed the connection unexpectedly",
			},
		},
	},
}

local ACCESS = "{method} {path} {status} {duration}ms"

local AGENTS = {
	"Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
	"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36",
	"ShopApp/5.3.1 (iPhone; iOS 17.5)",
	"okhttp/4.12.0",
}

local NAMES = { "anna", "ben", "carla", "deniz", "emil", "jonas", "lea", "mia", "noah", "sofia" }
local SEARCHES = { "running shoes", "rain jacket", "usb-c cable", "coffee grinder", "desk lamp" }
local CARDS = { "visa", "mastercard", "amex", "paypal" }

---@param seed integer
---@return fun(n: integer): integer
local function rng(seed)
	local state = seed
	return function(n)
		-- Park-Miller: the product stays below 2^53, so doubles keep every bit.
		state = state * 16807 % 2147483647
		return math.floor(state / 2147483647 * n) + 1
	end
end

---@param rand fun(n: integer): integer
---@param len integer
---@return string
local function hex(rand, len)
	local out = {}
	for i = 1, len do
		out[i] = string.format("%x", rand(16) - 1)
	end

	return table.concat(out)
end

---@generic T
---@param rand fun(n: integer): integer
---@param list T[]
---@return T
local function pick(rand, list)
	return list[rand(#list)]
end

---@param tpl string
---@param req table<string, string|number>
---@return string
local function fill(tpl, req)
	return (tpl:gsub("{([%w_]+)}", req))
end

---@param status integer
---@return string
local function access_level(status)
	return status >= 500 and "error" or status >= 400 and "warn" or "info"
end

---What one request is about: who sent it, what it touched and how it ended.
---@param rand fun(n: integer): integer
---@param route LensDemoRoute
---@param level string
---@return table<string, string|number>
local function details(rand, route, level)
	local status = level == "error" and route.error.status or level == "warn" and route.warn_status or 200

	return {
		method = route.method,
		path = route.path,
		job = route.job,
		status = status,
		trace = hex(rand, 32),
		environment = rand(10) > 2 and "production" or "staging",
		client_ip = pick(rand, { "192.0.2.", "198.51.100.", "203.0.113." }) .. rand(254),
		agent = pick(rand, AGENTS),
		user = "u-" .. (1000 + rand(60)),
		email = pick(rand, NAMES) .. "@example.com",
		session = "sess_" .. hex(rand, 10),
		order = "ord_" .. hex(rand, 10),
		cart = "cart_" .. hex(rand, 8),
		charge = "ch_" .. hex(rand, 14),
		amount = string.format("%.2f", 5 + rand(30000) / 100),
		card = pick(rand, CARDS),
		items = rand(6),
		sku = "SKU-" .. (10000 + rand(900)),
		stock = rand(5),
		search = pick(rand, SEARCHES),
		count = rand(120),
		page = rand(8),
		attempt = rand(3) + 1,
	}
end

---@param rand fun(n: integer): integer
---@param at integer
---@param req table<string, string|number>
---@param name string
---@param level string
---@param message string
---@param err? LensDemoError
---@return table<string, any> doc ECS document
local function document(rand, at, req, name, level, message, err)
	local service = SERVICES[name]
	local host = rand(service.hosts)
	local doc = {
		["@timestamp"] = time.iso(at),
		level = level,
		message = message,
		logger = service.logger,
		service = { name = name, version = service.version, environment = req.environment },
		host = {
			name = string.format("%s-%02d", name, host),
			ip = string.format("10.0.%d.%d", service.subnet, 10 + host),
		},
		trace = { id = req.trace },
		span = { id = hex(rand, 16) },
		event = { duration = req.duration * 1000000 },
	}

	if req.method then
		doc.http = { request = { method = req.method }, response = { status_code = req.status } }
		doc.url = { path = req.path }
		doc.user = { id = req.user }
	end

	if name == "gateway" then
		doc.client = { ip = req.client_ip }
		doc.user_agent = { original = req.agent }
	elseif name == "checkout" then
		doc.cart = { id = req.cart }
	elseif name == "payments" then
		doc.order = { id = req.order }
		doc.payment = { amount = tonumber(req.amount), currency = "EUR", method = req.card }
	elseif name == "worker" then
		doc.job = { name = req.job, attempt = req.attempt }
	end

	if err then
		doc.error = { type = err.type, message = message, stack_trace = fill(table.concat(err.stack, "\n"), req) }
	end

	return doc
end

---The lines of one request that starts at `at`.
---@param rand fun(n: integer): integer
---@param at integer
---@return table<string, any>[]
local function request(rand, at)
	local route = pick(rand, ROUTES)
	local roll = rand(100)
	local level = roll <= 6 and "error" or roll <= 16 and "warn" or roll <= 24 and "debug" or "info"
	local req = details(rand, route, level)
	local docs = {}

	for hop, name in ipairs(route.hops) do
		local last = hop == #route.hops
		local err = last and level == "error" and route.error or nil
		req.duration = rand(err and 3000 or 400)

		local hop_level, text
		if name == "gateway" then
			hop_level, text = access_level(req.status --[[@as integer]]), ACCESS
		elseif err then
			hop_level, text = level, err.message
		elseif last then
			hop_level, text = level, pick(rand, route[level] --[[@as string[] ]])
		else
			hop_level, text = "info", route.middle
		end

		docs[#docs + 1] = document(rand, at + hop * rand(30), req, name, hop_level, fill(text, req), err)
	end

	return docs
end

---Requests going back in time from `now`, newest first.
---@param rand fun(n: integer): integer
---@param now integer
---@param count integer
---@return table<string, any>[]
local function documents(rand, now, count)
	local docs = {}
	local t = now

	while #docs < count do
		local minutes = (now - t) / 60000
		-- Busy in waves for the last 15 minutes, thinning out further back.
		local slower = math.max(1, (minutes - 12) / 2)
		t = t - rand(math.min((4800 + 3200 * math.sin(minutes * 1.3)) * slower, 180000))
		vim.list_extend(docs, request(rand, t))
	end

	return docs
end

---Appends new requests to the file, so following it shows live logs.
---@param rand fun(n: integer): integer
---@param path string
local function keep_writing(rand, path)
	local timer = assert(vim.uv.new_timer())
	timer:start(
		1000,
		1000,
		vim.schedule_wrap(function()
			if rand(10) <= 6 then
				vim.fn.writefile(vim.tbl_map(vim.json.encode, request(rand, time.now())), path, "a")
			end
		end)
	)
end

---Writes the demo logs to a temp file once and returns a file source that reads it.
---@return LensFileSource
function M.source()
	if source then
		return source
	end

	local rand = rng(42)
	local docs = documents(rand, time.now(), 1500)
	local lines = {}
	for i = #docs, 1, -1 do
		lines[#lines + 1] = vim.json.encode(docs[i])
	end

	local path = vim.fn.tempname() .. ".log"
	vim.fn.writefile(lines, path)
	keep_writing(rand, path)

	source = {
		name = "demo",
		type = "file",
		path = path,
		views = {
			{ name = "All logs", key = "1", columns = { "time", "level", "host.ip", "message" } },
			{
				name = "Errors",
				key = "2",
				query = "level: error",
				columns = { "time", "service.name", "error.type", "message" },
			},
			{
				name = "Checkout",
				key = "3",
				query = "service.name: (checkout or payments)",
				columns = { "time", "level", "service.name", "message" },
			},
			{
				name = "Requests",
				key = "4",
				query = "service.name: gateway",
				columns = { "time", "http.response.status_code", "http.request.method", "url.path", "client.ip" },
			},
		},
	}
	return source
end

return M
