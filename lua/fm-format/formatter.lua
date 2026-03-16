local M = {}

local DEFAULT_OPTS = {
  indent_size = 2,
  print_width = 80,
  space_in_parens = true, -- Func ( arg ) vs Func(arg)
}

local function make_indent(level, opts)
  return string.rep(" ", level * opts.indent_size)
end

local function get_text(node, source)
  return vim.treesitter.get_node_text(node, source)
end

local function is_comment(node)
  local t = node:type()
  return t == "line_comment" or t == "block_comment"
end

local function is_multiline(text)
  return text:find("\n") ~= nil
end

-- Strip leading/trailing whitespace
local function strip(text)
  return text:match("^%s*(.-)%s*$")
end

-- Forward declaration
local format_node

-- Format a comment with proper indentation
local function format_comment(node, source, indent, opts)
  local text = get_text(node, source)
  local ind = make_indent(indent, opts)

  if node:type() == "line_comment" then
    return ind .. text
  end

  -- Block comment: re-indent each line
  local lines = vim.split(text, "\n")
  local result = {}
  for i, line in ipairs(lines) do
    if i == 1 then
      table.insert(result, ind .. vim.trim(line))
    else
      local trimmed = vim.trim(line)
      if trimmed == "" then
        table.insert(result, "")
      else
        table.insert(result, ind .. "  " .. trimmed)
      end
    end
  end
  return table.concat(result, "\n")
end

-- Collect structural info from a node's children
local function collect_parts(node, source)
  local parts = {
    keywords = {},
    var_decls = {},
    expressions = {},
    comments = {},
    has_brackets = false,
    all = {},
  }

  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    local ct = child:type()

    local item = { node = child, type = ct, index = i }

    if ct == "keyword" then
      table.insert(parts.keywords, item)
      item.category = "keyword"
    elseif ct == "variable_declaration" then
      table.insert(parts.var_decls, item)
      item.category = "var_decl"
    elseif ct == "line_comment" or ct == "block_comment" then
      table.insert(parts.comments, item)
      item.category = "comment"
    elseif ct == "[" or ct == "]" then
      parts.has_brackets = true
      item.category = "bracket"
    elseif child:named() and ct ~= "function_name" and ct ~= "get_property" and ct ~= "operator" then
      table.insert(parts.expressions, item)
      item.category = "expression"
    else
      item.category = "other"
    end

    table.insert(parts.all, item)
  end

  return parts
end

-- Format a list of variable declarations
local function format_var_decls(decls, source, indent, opts)
  local ind = make_indent(indent, opts)
  local lines = {}

  for i, decl in ipairs(decls) do
    local name_nodes = decl.node:field("name")
    local value_nodes = decl.node:field("value")
    if #name_nodes == 0 or #value_nodes == 0 then
      -- Fallback: emit the raw text if fields are missing
      local raw = get_text(decl.node, source)
      local trailing = i < #decls and " ;" or ""
      table.insert(lines, ind .. strip(raw) .. trailing)
      goto continue
    end
    local name = get_text(name_nodes[1], source)
    local value = format_node(value_nodes[1], source, indent + 1, opts)

    local trailing = ""
    if i < #decls then
      trailing = " ;"
    end

    if is_multiline(value) then
      table.insert(lines, ind .. name .. " =")
      table.insert(lines, value .. trailing)
    else
      table.insert(lines, ind .. name .. " = " .. strip(value) .. trailing)
    end
    ::continue::
  end

  return table.concat(lines, "\n")
end

-- Format Let expression
local function format_let(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local ind1 = make_indent(indent + 1, opts)

  local parts = collect_parts(node, source)
  local keyword = #parts.keywords > 0 and get_text(parts.keywords[1].node, source) or "Let"

  local lines = { ind .. keyword .. " (" }

  if parts.has_brackets then
    table.insert(lines, ind1 .. "[")

    local var_text = format_var_decls(parts.var_decls, source, indent + 2, opts)
    table.insert(lines, var_text)

    table.insert(lines, ind1 .. "] ;")
    table.insert(lines, "")

    if #parts.expressions > 0 then
      local result = parts.expressions[#parts.expressions]
      local result_text = format_node(result.node, source, indent + 1, opts)
      table.insert(lines, result_text)
    end
  else
    -- Simple form: Let ( $var = val ; result )
    if #parts.var_decls > 0 then
      local var_text = format_var_decls(parts.var_decls, source, indent + 1, opts)
      table.insert(lines, var_text .. " ;")
    end
    table.insert(lines, "")

    if #parts.expressions > 0 then
      local result = parts.expressions[#parts.expressions]
      local result_text = format_node(result.node, source, indent + 1, opts)
      table.insert(lines, result_text)
    end
  end

  table.insert(lines, ind .. ")")
  return table.concat(lines, "\n")
end

-- Format If expression
local function format_if(node, source, indent, opts)
  local ind = make_indent(indent, opts)

  local parts = collect_parts(node, source)
  local keyword = #parts.keywords > 0 and get_text(parts.keywords[1].node, source) or "If"

  local condition_nodes = node:field("condition")
  local then_nodes = node:field("then")
  local else_nodes = node:field("else")

  local condition_text = condition_nodes[1] and format_node(condition_nodes[1], source, indent + 1, opts) or ""
  local then_text = then_nodes[1] and format_node(then_nodes[1], source, indent + 1, opts) or ""
  local else_text = else_nodes[1] and format_node(else_nodes[1], source, indent + 1, opts) or nil

  -- Try inline
  if not is_multiline(condition_text) and not is_multiline(then_text)
      and (not else_text or not is_multiline(else_text)) then
    local sp = opts.space_in_parens and " " or ""
    local inline
    if else_text then
      inline = keyword .. " (" .. sp .. strip(condition_text) .. " ; "
               .. strip(then_text) .. " ; "
               .. strip(else_text) .. sp .. ")"
    else
      inline = keyword .. " (" .. sp .. strip(condition_text) .. " ; "
               .. strip(then_text) .. sp .. ")"
    end
    if #ind + #inline <= opts.print_width then
      return ind .. inline
    end
  end

  -- Multi-line
  local lines = { ind .. keyword .. " (" }
  table.insert(lines, condition_text .. " ;")
  if else_text then
    table.insert(lines, then_text .. " ;")
    table.insert(lines, else_text)
  else
    table.insert(lines, then_text)
  end
  table.insert(lines, ind .. ")")
  return table.concat(lines, "\n")
end

-- Format Case expression
local function format_case(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local ind1 = make_indent(indent + 1, opts)

  local parts = collect_parts(node, source)
  local keyword = #parts.keywords > 0 and get_text(parts.keywords[1].node, source) or "Case"

  local exprs = parts.expressions
  local num_exprs = #exprs
  local has_default = (num_exprs % 2 == 1)
  local num_pairs = math.floor(num_exprs / 2)

  local lines = { ind .. keyword .. " (" }

  for p = 1, num_pairs do
    local test_idx = (p - 1) * 2 + 1
    local result_idx = test_idx + 1
    local test_text = format_node(exprs[test_idx].node, source, indent + 1, opts)
    local result_text = format_node(exprs[result_idx].node, source, indent + 1, opts)

    local trailing = ""
    if p < num_pairs or has_default then
      trailing = " ;"
    end

    -- Try to fit pair on one line
    local pair_line = strip(test_text) .. " ; " .. strip(result_text) .. trailing

    if not is_multiline(test_text) and not is_multiline(result_text)
        and #ind1 + #pair_line <= opts.print_width then
      table.insert(lines, ind1 .. pair_line)
    else
      table.insert(lines, test_text .. " ;")
      table.insert(lines, result_text .. trailing)
    end
  end

  if has_default then
    local default_text = format_node(exprs[num_exprs].node, source, indent + 1, opts)
    table.insert(lines, default_text)
  end

  table.insert(lines, ind .. ")")
  return table.concat(lines, "\n")
end

-- Format While expression
local function format_while(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local ind1 = make_indent(indent + 1, opts)

  local init_vars = {}
  local loop_vars = {}
  local condition = nil
  local result = nil
  local in_first_bracket = false
  local in_second_bracket = false
  local passed_first_bracket = false
  local keyword_text = "While"

  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    local ct = child:type()

    if ct == "keyword" then
      keyword_text = get_text(child, source)
    elseif ct == "[" then
      if not passed_first_bracket then
        in_first_bracket = true
      else
        in_second_bracket = true
      end
    elseif ct == "]" then
      if in_first_bracket then
        in_first_bracket = false
        passed_first_bracket = true
      elseif in_second_bracket then
        in_second_bracket = false
      end
    elseif ct == "variable_declaration" then
      if in_first_bracket then
        table.insert(init_vars, { node = child })
      elseif in_second_bracket then
        table.insert(loop_vars, { node = child })
      end
    elseif child:named() and not is_comment(child) and ct ~= "keyword" then
      if not condition then
        condition = child
      else
        result = child
      end
    end
  end

  local lines = { ind .. keyword_text .. " (" }

  -- Init variables
  table.insert(lines, ind1 .. "[")
  if #init_vars > 0 then
    local init_text = format_var_decls(init_vars, source, indent + 2, opts)
    table.insert(lines, init_text)
  end
  table.insert(lines, ind1 .. "] ;")
  table.insert(lines, "")

  -- Condition
  if condition then
    local cond_text = format_node(condition, source, indent + 1, opts)
    table.insert(lines, cond_text .. " ;")
  end
  table.insert(lines, "")

  -- Loop variables
  table.insert(lines, ind1 .. "[")
  if #loop_vars > 0 then
    local loop_text = format_var_decls(loop_vars, source, indent + 2, opts)
    table.insert(lines, loop_text)
  end
  table.insert(lines, ind1 .. "] ;")
  table.insert(lines, "")

  -- Result
  if result then
    local result_text = format_node(result, source, indent + 1, opts)
    table.insert(lines, result_text)
  end

  table.insert(lines, ind .. ")")
  return table.concat(lines, "\n")
end

-- Format function call
local function format_function_call(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local sp = opts.space_in_parens and " " or ""

  local func_name = nil
  local args = {}

  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    local ct = child:type()
    if ct == "function_name" then
      func_name = get_text(child, source)
    elseif child:named() and not is_comment(child) then
      table.insert(args, child)
    end
  end

  func_name = func_name or "Unknown"

  if #args == 0 then
    return ind .. func_name
  end

  -- Format all args at indent+1
  local formatted_args = {}
  local all_single_line = true
  for _, arg in ipairs(args) do
    local text = format_node(arg, source, indent + 1, opts)
    table.insert(formatted_args, text)
    if is_multiline(text) then
      all_single_line = false
    end
  end

  -- Try inline
  if all_single_line then
    local stripped = {}
    for _, text in ipairs(formatted_args) do
      table.insert(stripped, strip(text))
    end
    local args_str = table.concat(stripped, " ; ")
    local inline = func_name .. " (" .. sp .. args_str .. sp .. ")"
    if #ind + #inline <= opts.print_width then
      return ind .. inline
    end
  end

  -- Multi-line
  local lines = { ind .. func_name .. " (" }
  for i, text in ipairs(formatted_args) do
    if i < #args then
      table.insert(lines, text .. " ;")
    else
      table.insert(lines, text)
    end
  end
  table.insert(lines, ind .. ")")
  return table.concat(lines, "\n")
end

-- Main recursive formatter
-- Returns a string with absolute indentation on all lines.
-- The `indent` parameter is the base indentation level for this node.
format_node = function(node, source, indent, opts)
  local t = node:type()
  local ind = make_indent(indent, opts)

  -- Comments
  if t == "line_comment" or t == "block_comment" then
    return format_comment(node, source, indent, opts)
  end

  -- Leaf nodes
  if t == "string_literal" or t == "number_literal"
      or t == "local_variable" or t == "global_variable"
      or t == "literal_text" or t == "field_reference" then
    return ind .. get_text(node, source)
  end

  -- Parenthesized expression
  if t == "parenthesized_expression" then
    local inner = node:named_child(0)
    if inner and not is_comment(inner) then
      local inner_text = format_node(inner, source, indent, opts)
      if is_multiline(inner_text) then
        return ind .. "(\n" .. inner_text .. "\n" .. ind .. ")"
      else
        return ind .. "(" .. strip(inner_text) .. ")"
      end
    end
    return ind .. get_text(node, source)
  end

  -- Variable declaration
  if t == "variable_declaration" then
    local name_nodes = node:field("name")
    local value_nodes = node:field("value")
    if #name_nodes > 0 and #value_nodes > 0 then
      local name = get_text(name_nodes[1], source)
      local value = format_node(value_nodes[1], source, indent + 1, opts)
      if is_multiline(value) then
        return ind .. name .. " =\n" .. value
      else
        return ind .. name .. " = " .. strip(value)
      end
    end
    return ind .. get_text(node, source)
  end

  -- Binary expression
  if t == "binary_expression" then
    local left, op, right
    for i = 0, node:child_count() - 1 do
      local child = node:child(i)
      if child:type() == "operator" then
        op = get_text(child, source)
      elseif child:named() and not is_comment(child) then
        if not left then
          left = child
        else
          right = child
        end
      end
    end
    if left and op and right then
      local left_text = format_node(left, source, indent, opts)
      local right_text = format_node(right, source, indent, opts)
      return strip(left_text) .. " " .. op .. " " .. strip(right_text)
    end
    return ind .. get_text(node, source)
  end

  -- Unary expression
  if t == "unary_expression" then
    local op, expr
    for i = 0, node:child_count() - 1 do
      local child = node:child(i)
      if child:type() == "operator" then
        op = get_text(child, source)
      elseif child:named() and not is_comment(child) then
        expr = child
      end
    end
    if op and expr then
      local expr_text = format_node(expr, source, indent, opts)
      if op == "-" then
        return ind .. "-" .. strip(expr_text)
      else
        return ind .. op .. " " .. strip(expr_text)
      end
    end
    return ind .. get_text(node, source)
  end

  -- Get function
  if t == "get_function" then
    local func_name_text, prop_text
    for i = 0, node:child_count() - 1 do
      local child = node:child(i)
      if child:type() == "function_name" then
        func_name_text = get_text(child, source)
      elseif child:type() == "get_property" then
        prop_text = get_text(child, source)
      end
    end
    local sp = opts.space_in_parens and " " or ""
    return ind .. (func_name_text or "Get") .. " (" .. sp .. (prop_text or "") .. sp .. ")"
  end

  -- Function call
  if t == "function_call" then
    return format_function_call(node, source, indent, opts)
  end

  -- Control flow
  if t == "let_expression" then
    return format_let(node, source, indent, opts)
  end
  if t == "if_expression" then
    return format_if(node, source, indent, opts)
  end
  if t == "case_expression" then
    return format_case(node, source, indent, opts)
  end
  if t == "while_expression" then
    return format_while(node, source, indent, opts)
  end

  -- Source file
  if t == "source_file" then
    local items = {}
    for i = 0, node:named_child_count() - 1 do
      local child = node:named_child(i)
      table.insert(items, format_node(child, source, 0, opts))
    end
    return table.concat(items, "\n\n")
  end

  -- Fallback: preserve original text
  return ind .. get_text(node, source)
end

function M.format(bufnr, opts)
  opts = vim.tbl_deep_extend("force", DEFAULT_OPTS, opts or {})
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end

  -- Strip carriage returns (\r) that appear as ^M in the buffer,
  -- which can cause the tree-sitter parser to produce malformed nodes
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local cleaned = false
  for i, line in ipairs(lines) do
    if line:find("\r") then
      lines[i] = line:gsub("\r", "")
      cleaned = true
    end
  end
  if cleaned then
    vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  end

  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, "filemaker")
  if not ok or not parser then
    vim.notify("fm-format: filemaker tree-sitter parser not found", vim.log.levels.ERROR)
    return
  end

  local trees = parser:parse()
  if not trees or not trees[1] then
    vim.notify("fm-format: failed to parse buffer", vim.log.levels.ERROR)
    return
  end

  local root = trees[1]:root()
  local formatted = format_node(root, bufnr, 0, opts)

  -- Ensure single trailing newline
  formatted = formatted:gsub("\n*$", "")

  local new_lines = vim.split(formatted, "\n")
  table.insert(new_lines, "")

  -- Save cursor position
  local cursor = vim.api.nvim_win_get_cursor(0)

  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)

  -- Restore cursor (clamp to new line count)
  local max_line = vim.api.nvim_buf_line_count(bufnr)
  cursor[1] = math.min(cursor[1], max_line)
  pcall(vim.api.nvim_win_set_cursor, 0, cursor)
end

M._format_node = format_node
M._DEFAULT_OPTS = DEFAULT_OPTS

return M
