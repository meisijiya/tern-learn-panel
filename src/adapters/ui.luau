--!strict
-- Thin wrapper over tern.ui. Host and UI modules build nodes only through here.

local tern = require("tern")
local U = tern.ui

local M = {}

M.ui = U

function M.node(kind: string, props: any?, children: any?): any
	return U.node(kind, props, children)
end

function M.col(children: any?, props: any?): any
	local node = U.col(children)
	if props then
		for k, v in props do
			local p = node.p or {}
			p[k] = v
			node.p = p
		end
	end
	return node
end

function M.row(children: any?, props: any?): any
	local node = U.row(children)
	if props then
		for k, v in props do
			local p = node.p or {}
			p[k] = v
			node.p = p
		end
	end
	return node
end

function M.text(spans: any, props: any?): any
	local node = U.text(spans)
	if props then
		for k, v in props do
			local p = node.p or {}
			p[k] = v
			node.p = p
		end
	end
	return node
end

function M.span(text: string, style: string?): any
	return U.span(text, style)
end

function M.button(label: string, props: any?): any
	return U.button(label, props)
end

function M.badge(label: string, tone: string?): any
	return U.badge(label, tone)
end

function M.kv(items: any): any
	return U.kv(items)
end

function M.stats(items: any): any
	return U.stats(items)
end

function M.md(text: string): any
	return U.md(text)
end

function M.code(text: string, lang: string?): any
	return U.code(text, lang)
end

function M.with(node: any, props: { [string]: any }): any
	local p = node.p or {}
	for k, v in props do
		p[k] = v
	end
	node.p = p
	return node
end

return M
