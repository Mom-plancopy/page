-- ProgramSim
-- A tiny Luau-like interpreter.

export type Function = {
	Code: string,
	Environment: {[string]: any},
	Execute: () -> any,
}

local ProgramSim = {}

-- CONFIGURATION

local escapes = {
	n = "\n",
	t = "\t",
	r = "\r",
	["0"] = "\0",
	["\\"] = "\\",
	['"'] = '"',
	["'"] = "'",
}

local function isTruthy(value)
	return value ~= false and value ~= nil
end

-- TOKENIZER

local symbols = {
	"==", "~=", "<=", ">=", "..",
	"+", "-", "*", "/", "%", "^",
	"<", ">", "(", ")", "{", "}",
	"[", "]", ".", ",", ";", "=",
	":", "#",
}

local function tokenize(code: string)
	local tokens = {}
	local i = 1
	local line = 1

	local function add(kind, value)
		table.insert(tokens, {
			kind = kind,
			value = value,
			line = line,
		})
	end

	while i <= #code do
		local char = code:sub(i, i)

		if char == "\n" then
			line += 1
			i += 1

		elseif char:match("%s") then
			i += 1

		elseif code:sub(i, i + 1) == "--" then
			while i <= #code and code:sub(i, i) ~= "\n" do
				i += 1
			end

		elseif char == '"' or char == "'" then
			local quote = char
			local result = {}
			local closed = false

			i += 1

			while i <= #code do
				local current = code:sub(i, i)

				if current == quote then
					closed = true
					i += 1
					break

				elseif current == "\\" then
					local nextChar = code:sub(i + 1, i + 1)
					local replacement = escapes[nextChar]

					if replacement == nil then
						error("Unknown escape: \\" .. nextChar)
					end

					table.insert(result, replacement)
					i += 2

				else
					if current == "\n" then
						line += 1
					end

					table.insert(result, current)
					i += 1
				end
			end

			if not closed then
				error("Unterminated string")
			end

			add("literal", table.concat(result))

		-- NUMBERS: decimal, hexadecimal, scientific notation
		elseif char:match("%d")
			or (
				char == "."
				and code:sub(i + 1, i + 1):match("%d")
			) then

			local start = i

			if code:sub(i, i + 1):lower() == "0x" then
				-- Hexadecimal
				i += 2

				local hexStart = i

				while i <= #code
					and code:sub(i, i):match("[%da-fA-F]") do
					i += 1
				end

				if i == hexStart then
					error("Invalid hexadecimal number")
				end

			else
				-- Integer part
				while i <= #code
					and code:sub(i, i):match("%d") do
					i += 1
				end

				-- Decimal part
				if code:sub(i, i) == "."
					and code:sub(i + 1, i + 1) ~= "." then

					i += 1

					while i <= #code
						and code:sub(i, i):match("%d") do
						i += 1
					end
				end

				-- Scientific notation
				local exponent = code:sub(i, i)

				if exponent == "e" or exponent == "E" then
					i += 1

					local sign = code:sub(i, i)

					if sign == "+" or sign == "-" then
						i += 1
					end

					local exponentStart = i

					while i <= #code
						and code:sub(i, i):match("%d") do
						i += 1
					end

					if i == exponentStart then
						error("Invalid scientific notation")
					end
				end
			end

			local numberText = code:sub(start, i - 1)
			local number = tonumber(numberText)

			if number == nil then
				error("Invalid number: " .. numberText)
			end

			add("literal", number)

		elseif char:match("[%a_]") then
			local start = i

			while i <= #code
				and code:sub(i, i):match("[%w_]") do
				i += 1
			end

			add("name", code:sub(start, i - 1))

		else
			local matched = nil

			for _, symbol in ipairs(symbols) do
				if code:sub(i, i + #symbol - 1) == symbol then
					matched = symbol
					break
				end
			end

			if not matched then
				error("Unexpected character: " .. char)
			end

			add("symbol", matched)
			i += #matched
		end
	end

	add("eof", "<eof>")

	return tokens
end

-- OPERATOR PRECEDENCE

local precedence = {
	["or"] = 1,
	["and"] = 2,

	["=="] = 3,
	["~="] = 3,
	["<"] = 3,
	[">"] = 3,
	["<="] = 3,
	[">="] = 3,

	[".."] = 3.5,

	["+"] = 4,
	["-"] = 4,

	["*"] = 5,
	["/"] = 5,
	["%"] = 5,

	["^"] = 6,
}

local rightAssociative = {
	["^"] = true,
	[".."] = true,
}

-- PARSER

local function parse(tokens)
	local position = 1
	local loopDepth = 0

	local function peek(offset)
		return tokens[position + (offset or 0)]
	end

	local function consume()
		local token = peek()
		position += 1
		return token
	end

	local function match(value)
		if peek().value == value then
			consume()
			return true
		end

		return false
	end

	local function expect(value)
		local token = consume()

		if token.value ~= value then
			error(
				"Line " .. token.line ..
				": Expected '" .. value ..
				"', got '" .. tostring(token.value) .. "'"
			)
		end

		return token
	end

	local parseExpression
	local parseStatement
	local parseBlock

	local function parseParameters()
		expect("(")

		local params = {}

		if peek().value ~= ")" then
			repeat
				local token = consume()

				if token.kind ~= "name" then
					error("Expected parameter name")
				end

				table.insert(params, token.value)
			until not match(",")
		end

		expect(")")

		return params
	end

	local function parseFunctionBody()
		local params = parseParameters()
		local previousLoopDepth = loopDepth
		loopDepth = 0

		local body = parseBlock({
			["end"] = true,
		})

		expect("end")
		loopDepth = previousLoopDepth

		return {
			kind = "function",
			params = params,
			body = body,
		}
	end

	local function parsePrimary()
		local token = consume()

		if token.kind == "literal" then
			return {
				kind = "literal",
				value = token.value,
			}
		end

		if token.value == "true" then
			return {kind = "literal", value = true}
		elseif token.value == "false" then
			return {kind = "literal", value = false}
		elseif token.value == "nil" then
			return {kind = "literal", value = nil}
		end

		if token.value == "(" then
			local expression = parseExpression(1)
			expect(")")
			return expression
		end

		if token.value == "function" then
			return parseFunctionBody()
		end

		-- Inline conditional expression
		if token.value == "if" then
			local branches = {}

			local condition = parseExpression(1)
			expect("then")

			local value = parseExpression(1)

			table.insert(branches, {
				condition = condition,
				value = value,
			})

			while match("elseif") do
				local elseifCondition = parseExpression(1)
				expect("then")

				local elseifValue = parseExpression(1)

				table.insert(branches, {
					condition = elseifCondition,
					value = elseifValue,
				})
			end

			expect("else")

			local elseValue = parseExpression(1)

			return {
				kind = "ifexpression",
				branches = branches,
				elseValue = elseValue,
			}
		end

		if token.value == "-" or token.value == "not"
			or token.value == "#" then

			local priority = 6

			if token.value == "not" then
				priority = 3
			end

			return {
				kind = "unary",
				operator = token.value,
				expression = parseExpression(priority),
			}
		end

		if token.value == "{" then
			local fields = {}

			while peek().value ~= "}" do
				local key = nil
				local value = nil

				if match("[") then
					key = parseExpression(1)
					expect("]")
					expect("=")
					value = parseExpression(1)

				elseif peek().kind == "name"
					and peek(1).value == "=" then

					key = {
						kind = "literal",
						value = consume().value,
					}

					expect("=")
					value = parseExpression(1)

				else
					value = parseExpression(1)
				end

				table.insert(fields, {
					key = key,
					value = value,
				})

				if not match(",") and not match(";") then
					break
				end
			end

			expect("}")

			return {
				kind = "table",
				fields = fields,
			}
		end

		if token.kind == "name" then
			return {
				kind = "variable",
				name = token.value,
			}
		end

		error("Unexpected token: " .. tostring(token.value))
	end

	local function parsePostfix(node)
		while true do
			if match(".") then
				local name = consume()

				if name.kind ~= "name" then
					error("Expected property name")
				end

				node = {
					kind = "index",
					object = node,
					key = {
						kind = "literal",
						value = name.value,
					},
				}

			elseif match("[") then
				local key = parseExpression(1)
				expect("]")

				node = {
					kind = "index",
					object = node,
					key = key,
				}

			elseif match("(") then
				local args = {}

				if peek().value ~= ")" then
					repeat
						table.insert(args, parseExpression(1))
					until not match(",")
				end

				expect(")")

				node = {
					kind = "call",
					callee = node,
					args = args,
				}

			elseif match(":") then
				local name = consume()

				if name.kind ~= "name" then
					error("Expected method name")
				end

				expect("(")

				local args = {}

				if peek().value ~= ")" then
					repeat
						table.insert(args, parseExpression(1))
					until not match(",")
				end

				expect(")")

				node = {
					kind = "methodcall",
					object = node,
					method = name.value,
					args = args,
				}

			else
				break
			end
		end

		return node
	end

	parseExpression = function(minPrecedence)
		local left = parsePostfix(parsePrimary())

		while true do
			local operator = peek().value
			local priority = precedence[operator]

			if not priority or priority < minPrecedence then
				break
			end

			consume()

			local nextPrecedence = priority

			if not rightAssociative[operator] then
				nextPrecedence += 1
			end

			local right = parseExpression(nextPrecedence)

			left = {
				kind = "binary",
				operator = operator,
				left = left,
				right = right,
			}
		end

		return left
	end

	parseStatement = function()
		-- IF / ELSEIF / ELSE
		if match("if") then
			local branches = {}

			local condition = parseExpression(1)
			expect("then")

			local body = parseBlock({
				["elseif"] = true,
				["else"] = true,
				["end"] = true,
			})

			table.insert(branches, {
				condition = condition,
				body = body,
			})

			while match("elseif") do
				local elseifCondition = parseExpression(1)
				expect("then")

				local elseifBody = parseBlock({
					["elseif"] = true,
					["else"] = true,
					["end"] = true,
				})

				table.insert(branches, {
					condition = elseifCondition,
					body = elseifBody,
				})
			end

			local elseBody = nil

			if match("else") then
				elseBody = parseBlock({
					["end"] = true,
				})
			end

			expect("end")

			return {
				kind = "if",
				branches = branches,
				elseBody = elseBody,
			}
		end

		-- WHILE
		if match("while") then
			local condition = parseExpression(1)
			expect("do")

			loopDepth += 1

			local body = parseBlock({
				["end"] = true,
			})

			loopDepth -= 1

			expect("end")

			return {
				kind = "while",
				condition = condition,
				body = body,
			}
		end

		-- FOR
		if match("for") then
			local names = {}

			local first = consume()

			if first.kind ~= "name" then
				error("Expected loop variable")
			end

			table.insert(names, first.value)

			while match(",") do
				local name = consume()

				if name.kind ~= "name" then
					error("Expected loop variable")
				end

				table.insert(names, name.value)
			end

			if match("=") then
				if #names ~= 1 then
					error("Numeric for expects one variable")
				end

				local startValue = parseExpression(1)
				expect(",")

				local endValue = parseExpression(1)
				local stepValue = nil

				if match(",") then
					stepValue = parseExpression(1)
				end

				expect("do")

				loopDepth += 1
				local body = parseBlock({["end"] = true})
				loopDepth -= 1

				expect("end")

				return {
					kind = "numericfor",
					name = names[1],
					startValue = startValue,
					endValue = endValue,
					stepValue = stepValue,
					body = body,
				}
			end

			expect("in")

			local iterator = parseExpression(1)
			expect("do")

			loopDepth += 1
			local body = parseBlock({["end"] = true})
			loopDepth -= 1

			expect("end")

			return {
				kind = "genericfor",
				names = names,
				iterator = iterator,
				body = body,
			}
		end

		-- BREAK / CONTINUE
		if match("break") then
			if loopDepth == 0 then
				error("break outside loop")
			end

			return {kind = "break"}
		end

		if match("continue") then
			if loopDepth == 0 then
				error("continue outside loop")
			end

			return {kind = "continue"}
		end

		-- LOCAL VARIABLES
		if match("local") then
			local name = consume()

			if name.kind ~= "name" then
				error("Expected variable name")
			end

			local value = nil

			if match("=") then
				value = parseExpression(1)
			end

			return {
				kind = "local",
				name = name.value,
				value = value,
			}
		end

		-- NAMED FUNCTIONS
		if match("function") then
			local name = consume()

			if name.kind ~= "name" then
				error("Expected function name")
			end

			local func = parseFunctionBody()

			return {
				kind = "localfunction",
				name = name.value,
				value = func,
			}
		end

		-- RETURN
		if match("return") then
			local value = nil

			if peek().value ~= "end"
				and peek().value ~= "elseif"
				and peek().value ~= "else"
				and peek().value ~= "<eof>"
				and peek().value ~= ";" then
				value = parseExpression(1)
			end

			return {
				kind = "return",
				value = value,
			}
		end

		-- DO / END
		if match("do") then
			local body = parseBlock({["end"] = true})
			expect("end")

			return {
				kind = "do",
				body = body,
			}
		end

		-- ASSIGNMENT OR EXPRESSION
		local expression = parseExpression(1)

		if match("=") then
			return {
				kind = "assign",
				target = expression,
				value = parseExpression(1),
			}
		end

		return {
			kind = "expression",
			value = expression,
		}
	end

	parseBlock = function(terminators)
		local statements = {}

		while not terminators[peek().value]
			and peek().kind ~= "eof" do

			if not match(";") then
				table.insert(statements, parseStatement())
			end
		end

		return statements
	end

	local program = parseBlock({
		["<eof>"] = true,
	})

	expect("<eof>")

	return program
end

-- RUNTIME SCOPES

local function newScope(parent, values)
	return {
		parent = parent,
		values = values or {},
		declared = {},
	}
end

local function declare(scope, name, value)
	scope.declared[name] = true
	scope.values[name] = value
end

local function findScope(scope, name)
	local current = scope

	while current do
		if current.declared[name]
			or rawget(current.values, name) ~= nil then
			return current
		end

		current = current.parent
	end

	return nil
end

local function lookup(scope, name)
	local found = findScope(scope, name)

	if found then
		return found.values[name]
	end

	error("Unknown variable: " .. name)
end

local function assign(scope, name, value)
	local found = findScope(scope, name)

	if not found then
		error("Cannot assign unknown variable: " .. name)
	end

	found.values[name] = value
end

-- RUNTIME

local evaluate
local executeBlock

local function callValue(func, args)
	if type(func) == "function" then
		return func(table.unpack(args, 1, args.n))
	end

	if type(func) ~= "table" or not func.isFunction then
		error("Attempt to call a non-function")
	end

	local functionScope = newScope(func.scope)

	for i, param in ipairs(func.params) do
		declare(functionScope, param, args[i])
	end

	local returned, value = executeBlock(func.body, functionScope)

	return value
end

local function applyOperator(operator, left, right)
	if operator == "==" then
		return left == right
	elseif operator == "~=" then
		return left ~= right
	elseif operator == ".." then
		return tostring(left) .. tostring(right)
	elseif operator == "<" then
		return left < right
	elseif operator == ">" then
		return left > right
	elseif operator == "<=" then
		return left <= right
	elseif operator == ">=" then
		return left >= right
	end

	if type(left) ~= "number" or type(right) ~= "number" then
		error("Operator " .. operator .. " expects numbers")
	end

	if operator == "+" then
		return left + right
	elseif operator == "-" then
		return left - right
	elseif operator == "*" then
		return left * right
	elseif operator == "/" then
		return left / right
	elseif operator == "%" then
		return left % right
	elseif operator == "^" then
		return left ^ right
	end

	error("Unknown operator: " .. operator)
end

evaluate = function(node, scope)
	if node.kind == "literal" then
		return node.value

	elseif node.kind == "variable" then
		return lookup(scope, node.name)

	elseif node.kind == "function" then
		return {
			isFunction = true,
			params = node.params,
			body = node.body,
			scope = scope,
		}

	elseif node.kind == "ifexpression" then
		for _, branch in ipairs(node.branches) do
			if isTruthy(evaluate(branch.condition, scope)) then
				return evaluate(branch.value, scope)
			end
		end

		return evaluate(node.elseValue, scope)

	elseif node.kind == "unary" then
		local value = evaluate(node.expression, scope)

		if node.operator == "-" then
			return -value
		elseif node.operator == "not" then
			return not value
		elseif node.operator == "#" then
			return #value
		end

	elseif node.kind == "binary" then
		local left = evaluate(node.left, scope)

		if node.operator == "and" then
			if not isTruthy(left) then
				return left
			end

			return evaluate(node.right, scope)

		elseif node.operator == "or" then
			if isTruthy(left) then
				return left
			end

			return evaluate(node.right, scope)
		end

		local right = evaluate(node.right, scope)

		return applyOperator(node.operator, left, right)

	elseif node.kind == "table" then
		local result = {}
		local arrayIndex = 1

		for _, field in ipairs(node.fields) do
			local value = evaluate(field.value, scope)

			if field.key then
				local key = evaluate(field.key, scope)
				result[key] = value
			else
				result[arrayIndex] = value
				arrayIndex += 1
			end
		end

		return result

	elseif node.kind == "index" then
		local object = evaluate(node.object, scope)
		local key = evaluate(node.key, scope)

		return object[key]

	elseif node.kind == "call" then
		local func = evaluate(node.callee, scope)
		local args = {n = #node.args}

		for i, arg in ipairs(node.args) do
			args[i] = evaluate(arg, scope)
		end

		return callValue(func, args)

	elseif node.kind == "methodcall" then
		local object = evaluate(node.object, scope)
		local func = object[node.method]
		local args = {n = #node.args + 1}

		args[1] = object

		for i, arg in ipairs(node.args) do
			args[i + 1] = evaluate(arg, scope)
		end

		return callValue(func, args)
	end

	error("Unknown AST node: " .. tostring(node.kind))
end

-- EXECUTION ENGINE

executeBlock = function(statements, scope)
	for _, statement in ipairs(statements) do
		if statement.kind == "local" then
			local value = nil

			if statement.value then
				value = evaluate(statement.value, scope)
			end

			declare(scope, statement.name, value)

		elseif statement.kind == "localfunction" then
			declare(scope, statement.name, nil)

			local func = evaluate(statement.value, scope)

			assign(scope, statement.name, func)

		elseif statement.kind == "assign" then
			local value = evaluate(statement.value, scope)
			local target = statement.target

			if target.kind == "variable" then
				assign(scope, target.name, value)

			elseif target.kind == "index" then
				local object = evaluate(target.object, scope)
				local key = evaluate(target.key, scope)

				object[key] = value

			else
				error("Invalid assignment target")
			end

		elseif statement.kind == "expression" then
			evaluate(statement.value, scope)

		elseif statement.kind == "return" then
			local value = nil

			if statement.value then
				value = evaluate(statement.value, scope)
			end

			return "return", value

		elseif statement.kind == "break" then
			return "break", nil

		elseif statement.kind == "continue" then
			return "continue", nil

		elseif statement.kind == "do" then
			local childScope = newScope(scope)
			local signal, value = executeBlock(statement.body, childScope)

			if signal then
				return signal, value
			end

		elseif statement.kind == "if" then
			local selectedBody = nil

			for _, branch in ipairs(statement.branches) do
				if isTruthy(evaluate(branch.condition, scope)) then
					selectedBody = branch.body
					break
				end
			end

			if not selectedBody then
				selectedBody = statement.elseBody
			end

			if selectedBody then
				local childScope = newScope(scope)
				local signal, value = executeBlock(selectedBody, childScope)

				if signal then
					return signal, value
				end
			end

		elseif statement.kind == "while" then
			while isTruthy(evaluate(statement.condition, scope)) do
				local childScope = newScope(scope)
				local signal, value = executeBlock(statement.body, childScope)

				if signal == "return" then
					return signal, value
				elseif signal == "break" then
					break
				end
			end

		elseif statement.kind == "numericfor" then
			local startValue = evaluate(statement.startValue, scope)
			local endValue = evaluate(statement.endValue, scope)
			local stepValue = statement.stepValue
				and evaluate(statement.stepValue, scope)
				or 1

			if type(startValue) ~= "number"
				or type(endValue) ~= "number"
				or type(stepValue) ~= "number" then
				error("Numeric for requires numbers")
			end

			if stepValue == 0 then
				error("Numeric for step cannot be zero")
			end

			for i = startValue, endValue, stepValue do
				local childScope = newScope(scope)
				declare(childScope, statement.name, i)

				local signal, value = executeBlock(statement.body, childScope)

				if signal == "return" then
					return signal, value
				elseif signal == "break" then
					break
				end
			end

		elseif statement.kind == "genericfor" then
			local iterator = evaluate(statement.iterator, scope)

			if type(iterator) ~= "function" then
				error("Generic for expects an iterator function")
			end

			for a, b, c in iterator do
				local childScope = newScope(scope)
				local values = {a, b, c}

				for i, name in ipairs(statement.names) do
					declare(childScope, name, values[i])
				end

				local signal, value = executeBlock(statement.body, childScope)

				if signal == "return" then
					return signal, value
				elseif signal == "break" then
					break
				end
			end
		end
	end

	return nil, nil
end

-- MODULE CONSTRUCTOR
    
function ProgramSim.new(code: string, robloxBasicAccess:boolean?, robloxFullAccess:boolean?): Function --Set code to a Luau code you want to execute. The "isroblox" variable is also included. The "robloxBasicAccess" boolean only works IF you are in Roblox AND robloxBasicAccess is on. This will give basic features such as the workspace, players, and more. One thing it can't do? The ban hammer. The "robloxFullAccess" will give full access over the game.
	local environment = {}
	local globalScope = newScope(nil, environment)

    -- GLOBAL VARIABLES
    declare(globalScope, "_VERSION", _VERSION)
    declare(globalScope, "_G", environment)

    local function getType(item:any,fallback:(any)->string)
        if typeof(item) == "table" then
            if item.isFunction then
                local scope = item.scope
                if typeof(scope) ~= "table" then return fallback(item) end
                local body = item.body
                if typeof(body) ~= "table" then return fallback(item) end
                local params = item.params
                if typeof(params) ~= "table" then return fallback(item) end
                return "function"
            end
        end
        return fallback(item)
    end
    
    -- BASIC FUNCTIONS
    declare(globalScope, "assert", assert)
    declare(globalScope, "error", error)
    declare(globalScope, "print", print)
    declare(globalScope, "type", function(item:any)
        return getType(item,type)
    end)
    declare(globalScope, "typeof", function(item:any)
        return getType(item,typeof)
    end)
    declare(globalScope, "tostring", tostring)
    declare(globalScope, "tonumber", tonumber)
    declare(globalScope, "select", select)
    declare(globalScope, "unpack", unpack)
    
    -- TABLE OPERATIONS
    declare(globalScope, "pairs", pairs)
    declare(globalScope, "ipairs", ipairs)
    declare(globalScope, "next", next)
    declare(globalScope, "rawequal", rawequal)
    declare(globalScope, "rawget", rawget)
    declare(globalScope, "rawset", rawset)
    declare(globalScope, "rawlen", rawlen)
    declare(globalScope, "getmetatable", getmetatable)
    declare(globalScope, "setmetatable", setmetatable)
    
    -- ERROR HANDLING
    declare(globalScope, "pcall", pcall)
    declare(globalScope, "xpcall", xpcall)
    
    -- ENVIRONMENT FUNCTIONS
    declare(globalScope, "getfenv", getfenv)
    declare(globalScope, "setfenv", setfenv)
    
    -- MEMORY
    declare(globalScope, "gcinfo", gcinfo)
    
    -- STANDARD LIBRARIES
    declare(globalScope, "math", math)
    declare(globalScope, "string", string)
    declare(globalScope, "table", table)
    declare(globalScope, "coroutine", coroutine)
    declare(globalScope, "bit32", bit32)
    declare(globalScope, "utf8", utf8)
    
    -- OPTIONAL HOST LIBRARIES
    -- Only expose these when available.
    if buffer ~= nil then
        declare(globalScope, "buffer", buffer)
    end
    
    if vector ~= nil then
        declare(globalScope, "vector", vector)
    end
    
    -- ROBLOX DETECTION
    local success, runService = pcall(function()
        return game:GetService("RunService")
    end)
    
    local isroblox = success and runService ~= nil
    
    declare(globalScope, "isroblox", isroblox)
        
    local isroblox = success and runService ~= nil

	local object = {
		Code = code,
		Environment = environment,
	}

	object.Execute = function()
		local success, signal, value = pcall(function()
			local tokens = tokenize(object.Code)
			local ast = parse(tokens)

			return executeBlock(ast, globalScope)
		end)

		if not success then
			print("[ProgramSim ERROR] " .. tostring(signal))
			return nil
		end

		return value
	end

	return object :: any
end

return ProgramSim
