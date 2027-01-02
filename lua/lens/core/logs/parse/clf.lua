-- Reads Apache and nginx access logs, in the Common or Combined Log Format.
--
-- Example:
--   127.0.0.1 - bob [28/Dec/2026:15:51:44 +0100] "GET /api HTTP/1.1" 200 512 "-" "curl/8.0"
--   time, client, user, method, path, protocol, status, bytes, referer, user_agent

---@param line string
---@return LensFields|nil
return function(line)
	local client, user, time, request, status, bytes, rest =
		line:match('^(%S+) %S+ (%S+) %[([^%]]+)%] "(.-)" (%d%d%d) (%S+)(.*)$')
	if not client then
		return nil
	end

	local method, path, protocol = request:match("^(%S+) (%S+) ?(%S*)$")
	local referer, user_agent = rest:match('^ "(.-)" "(.-)"')
	return {
		time = time,
		client = client,
		user = user ~= "-" and user or nil,
		method = method,
		path = path,
		protocol = protocol ~= "" and protocol or nil,
		status = tonumber(status),
		bytes = tonumber(bytes),
		referer = referer ~= "-" and referer or nil,
		user_agent = user_agent,
	}
end
