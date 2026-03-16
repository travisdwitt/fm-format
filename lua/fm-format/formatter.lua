local M = {}

local DEFAULT_OPTS = {
  indent_size = 2,
  print_width = 80,
  space_in_parens = true, -- Func ( arg ) vs Func(arg)
}

local MULTILINE_FUNCTIONS = {
  If = true, Case = true, Let = true, While = true,
}

local LEAF_TYPES = {
  string_literal = true,
  number_literal = true,
  local_variable = true,
  global_variable = true,
  literal_text = true,
  field_reference = true,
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

local function strip(text)
  return text:match("^%s*(.-)%s*$")
end

local function get_keyword(node, source, default)
  for i = 0, node:child_count() - 1 do
    if node:child(i):type() == "keyword" then
      return get_text(node:child(i), source)
    end
  end
  return default
end

local format_node

local function format_comment(node, source, indent, opts)
  local text = get_text(node, source)
  local ind = make_indent(indent, opts)

  if node:type() == "line_comment" then
    return ind .. text
  end

  local lines = vim.split(text, "\n")
  local result = {}
  for i, line in ipairs(lines) do
    if i == 1 then
      result[#result + 1] = ind .. vim.trim(line)
    else
      local trimmed = vim.trim(line)
      result[#result + 1] = trimmed == "" and "" or (ind .. "  " .. trimmed)
    end
  end
  return table.concat(result, "\n")
end

local function collect_parts(node, source)
  local parts = {
    keywords = {},
    var_decls = {},
    expressions = {},
    has_brackets = false,
  }

  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    local ct = child:type()

    if ct == "keyword" then
      parts.keywords[#parts.keywords + 1] = { node = child }
    elseif ct == "variable_declaration" then
      parts.var_decls[#parts.var_decls + 1] = { node = child }
    elseif ct == "[" or ct == "]" then
      parts.has_brackets = true
    elseif child:named() and not is_comment(child)
        and ct ~= "function_name" and ct ~= "get_property" and ct ~= "operator" then
      parts.expressions[#parts.expressions + 1] = { node = child }
    end
  end

  return parts
end

local function format_var_decls(decls, source, indent, opts)
  local ind = make_indent(indent, opts)
  local lines = {}

  for i, decl in ipairs(decls) do
    local name_nodes = decl.node:field("name")
    local value_nodes = decl.node:field("value")
    if #name_nodes == 0 or #value_nodes == 0 then
      local trailing = i < #decls and " ;" or ""
      lines[#lines + 1] = ind .. strip(get_text(decl.node, source)) .. trailing
      goto continue
    end

    local name = get_text(name_nodes[1], source)
    local value = format_node(value_nodes[1], source, indent + 1, opts)
    local trailing = i < #decls and " ;" or ""

    if is_multiline(value) then
      lines[#lines + 1] = ind .. name .. " ="
      lines[#lines + 1] = value .. trailing
    else
      lines[#lines + 1] = ind .. name .. " = " .. strip(value) .. trailing
    end
    ::continue::
  end

  return table.concat(lines, "\n")
end

local function format_let(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local ind1 = make_indent(indent + 1, opts)
  local parts = collect_parts(node, source)
  local keyword = #parts.keywords > 0 and get_text(parts.keywords[1].node, source) or "Let"
  local lines = { ind .. keyword .. " (" }

  if parts.has_brackets then
    lines[#lines + 1] = ind1 .. "["
    lines[#lines + 1] = format_var_decls(parts.var_decls, source, indent + 2, opts)
    lines[#lines + 1] = ind1 .. "] ;"
    lines[#lines + 1] = ""

    if #parts.expressions > 0 then
      lines[#lines + 1] = format_node(parts.expressions[#parts.expressions].node, source, indent + 1, opts)
    end
  else
    if #parts.var_decls > 0 then
      lines[#lines + 1] = format_var_decls(parts.var_decls, source, indent + 1, opts) .. " ;"
    end
    lines[#lines + 1] = ""

    if #parts.expressions > 0 then
      lines[#lines + 1] = format_node(parts.expressions[#parts.expressions].node, source, indent + 1, opts)
    end
  end

  lines[#lines + 1] = ind .. ")"
  return table.concat(lines, "\n")
end

local function format_if(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local keyword = get_keyword(node, source, "If")

  local condition_nodes = node:field("condition")
  local then_nodes = node:field("then")
  local else_nodes = node:field("else")

  local condition_text = condition_nodes[1] and format_node(condition_nodes[1], source, indent + 1, opts) or ""
  local then_text = then_nodes[1] and format_node(then_nodes[1], source, indent + 1, opts) or ""
  local else_text = else_nodes[1] and format_node(else_nodes[1], source, indent + 1, opts) or nil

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

  local lines = { ind .. keyword .. " (" }
  lines[#lines + 1] = condition_text .. " ;"
  if else_text then
    lines[#lines + 1] = then_text .. " ;"
    lines[#lines + 1] = else_text
  else
    lines[#lines + 1] = then_text
  end
  lines[#lines + 1] = ind .. ")"
  return table.concat(lines, "\n")
end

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
    local trailing = (p < num_pairs or has_default) and " ;" or ""
    local pair_line = strip(test_text) .. " ; " .. strip(result_text) .. trailing

    if not is_multiline(test_text) and not is_multiline(result_text)
        and #ind1 + #pair_line <= opts.print_width then
      lines[#lines + 1] = ind1 .. pair_line
    else
      lines[#lines + 1] = test_text .. " ;"
      lines[#lines + 1] = result_text .. trailing
    end
  end

  if has_default then
    lines[#lines + 1] = format_node(exprs[num_exprs].node, source, indent + 1, opts)
  end

  lines[#lines + 1] = ind .. ")"
  return table.concat(lines, "\n")
end

local function format_while(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local ind1 = make_indent(indent + 1, opts)
  local init_vars = {}
  local loop_vars = {}
  local condition, result
  local in_first_bracket = false
  local in_second_bracket = false
  local passed_first_bracket = false
  local keyword = "While"

  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    local ct = child:type()

    if ct == "keyword" then
      keyword = get_text(child, source)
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
        init_vars[#init_vars + 1] = { node = child }
      elseif in_second_bracket then
        loop_vars[#loop_vars + 1] = { node = child }
      end
    elseif child:named() and not is_comment(child) then
      if not condition then
        condition = child
      else
        result = child
      end
    end
  end

  local lines = { ind .. keyword .. " (" }

  lines[#lines + 1] = ind1 .. "["
  if #init_vars > 0 then
    lines[#lines + 1] = format_var_decls(init_vars, source, indent + 2, opts)
  end
  lines[#lines + 1] = ind1 .. "] ;"
  lines[#lines + 1] = ""

  if condition then
    lines[#lines + 1] = format_node(condition, source, indent + 1, opts) .. " ;"
  end
  lines[#lines + 1] = ""

  lines[#lines + 1] = ind1 .. "["
  if #loop_vars > 0 then
    lines[#lines + 1] = format_var_decls(loop_vars, source, indent + 2, opts)
  end
  lines[#lines + 1] = ind1 .. "] ;"
  lines[#lines + 1] = ""

  if result then
    lines[#lines + 1] = format_node(result, source, indent + 1, opts)
  end

  lines[#lines + 1] = ind .. ")"
  return table.concat(lines, "\n")
end

local function format_function_call(node, source, indent, opts)
  local ind = make_indent(indent, opts)
  local sp = opts.space_in_parens and " " or ""
  local func_name
  local args = {}

  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    if child:type() == "function_name" then
      func_name = get_text(child, source)
    elseif child:named() and not is_comment(child) then
      args[#args + 1] = child
    end
  end

  func_name = func_name or "Unknown"

  if #args == 0 then
    return ind .. func_name
  end

  local formatted_args = {}
  local all_single_line = true
  for _, arg in ipairs(args) do
    local text = format_node(arg, source, indent + 1, opts)
    formatted_args[#formatted_args + 1] = text
    if is_multiline(text) then
      all_single_line = false
    end
  end

  if all_single_line and not (MULTILINE_FUNCTIONS[func_name] and #args > 1) then
    local stripped = {}
    for _, text in ipairs(formatted_args) do
      stripped[#stripped + 1] = strip(text)
    end
    local inline = func_name .. " (" .. sp .. table.concat(stripped, " ; ") .. sp .. ")"
    if #ind + #inline <= opts.print_width then
      return ind .. inline
    end
  end

  local lines = { ind .. func_name .. " (" }
  for i, text in ipairs(formatted_args) do
    lines[#lines + 1] = i < #formatted_args and (text .. " ;") or text
  end
  lines[#lines + 1] = ind .. ")"
  return table.concat(lines, "\n")
end

local FORMATTERS = {
  function_call = format_function_call,
  let_expression = format_let,
  if_expression = format_if,
  case_expression = format_case,
  while_expression = format_while,
}

format_node = function(node, source, indent, opts)
  local t = node:type()
  local ind = make_indent(indent, opts)

  if is_comment(node) then
    return format_comment(node, source, indent, opts)
  end

  if LEAF_TYPES[t] then
    return ind .. get_text(node, source)
  end

  if t == "parenthesized_expression" then
    local inner = node:named_child(0)
    if inner and not is_comment(inner) then
      local inner_text = format_node(inner, source, indent, opts)
      if is_multiline(inner_text) then
        return ind .. "(\n" .. inner_text .. "\n" .. ind .. ")"
      end
      return ind .. "(" .. strip(inner_text) .. ")"
    end
    return ind .. get_text(node, source)
  end

  if t == "variable_declaration" then
    local name_nodes = node:field("name")
    local value_nodes = node:field("value")
    if #name_nodes > 0 and #value_nodes > 0 then
      local name = get_text(name_nodes[1], source)
      local value = format_node(value_nodes[1], source, indent + 1, opts)
      if is_multiline(value) then
        return ind .. name .. " =\n" .. value
      end
      return ind .. name .. " = " .. strip(value)
    end
    return ind .. get_text(node, source)
  end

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
      local right_text = format_node(right, source, indent + 1, opts)

      if is_multiline(left_text) or is_multiline(right_text) then
        return left_text .. " " .. op .. "\n" .. right_text
      end

      local inline = strip(left_text) .. " " .. op .. " " .. strip(right_text)
      if #ind + #inline <= opts.print_width then
        return ind .. inline
      end

      return ind .. strip(left_text) .. " " .. op .. "\n"
             .. make_indent(indent + 1, opts) .. strip(right_text)
    end
    return ind .. get_text(node, source)
  end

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
      end
      return ind .. op .. " " .. strip(expr_text)
    end
    return ind .. get_text(node, source)
  end

  if t == "get_function" then
    local func_name_text, prop_text
    for i = 0, node:child_count() - 1 do
      local child = node:child(i)
      local ct = child:type()
      if ct == "function_name" then
        func_name_text = get_text(child, source)
      elseif ct == "get_property" then
        prop_text = get_text(child, source)
      end
    end
    local sp = opts.space_in_parens and " " or ""
    return ind .. (func_name_text or "Get") .. " (" .. sp .. (prop_text or "") .. sp .. ")"
  end

  local formatter = FORMATTERS[t]
  if formatter then
    return formatter(node, source, indent, opts)
  end

  if t == "source_file" then
    local items = {}
    for i = 0, node:named_child_count() - 1 do
      items[#items + 1] = format_node(node:named_child(i), source, 0, opts)
    end
    return table.concat(items, "\n\n")
  end

  return ind .. get_text(node, source)
end

function M.format(bufnr, opts)
  opts = vim.tbl_deep_extend("force", DEFAULT_OPTS, opts or {})
  bufnr = bufnr or 0
  if bufnr == 0 then
    bufnr = vim.api.nvim_get_current_buf()
  end

  -- Convert \r (Micro-style line endings) to proper \n line breaks so the
  -- tree-sitter parser sees individual lines instead of one collapsed string
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local expanded = {}
  local needs_update = false
  for _, line in ipairs(lines) do
    if line:find("\r") then
      needs_update = true
      for _, part in ipairs(vim.split(line, "\r", { plain = true })) do
        expanded[#expanded + 1] = part
      end
    else
      expanded[#expanded + 1] = line
    end
  end
  if needs_update then
    lines = expanded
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

  local formatted = format_node(trees[1]:root(), bufnr, 0, opts)
  formatted = formatted:gsub("\n*$", "")

  local new_lines = vim.split(formatted, "\n")
  new_lines[#new_lines + 1] = ""

  local cursor = vim.api.nvim_win_get_cursor(0)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)

  local max_line = vim.api.nvim_buf_line_count(bufnr)
  cursor[1] = math.min(cursor[1], max_line)
  pcall(vim.api.nvim_win_set_cursor, 0, cursor)
end

M._format_node = format_node
M._DEFAULT_OPTS = DEFAULT_OPTS

return M
