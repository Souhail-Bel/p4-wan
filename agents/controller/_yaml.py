"""Lightweight YAML parser fallback for environments without PyYAML.

Handles standard nested mappings, sequences, inline flow mappings/sequences,
booleans, numbers, strings, and comments.
"""
import ast
import json
import re

class YAMLError(Exception):
    pass


def _parse_scalar(val):
    val = val.strip()
    if not val or val == "~" or val.lower() == "null":
        return None
    if val.lower() == "true":
        return True
    if val.lower() == "false":
        return False
    if (val.startswith('"') and val.endswith('"')) or (val.startswith("'") and val.endswith("'")):
        return val[1:-1]
    # Inline JSON / flow mapping or sequence
    if (val.startswith("{") and val.endswith("}")) or (val.startswith("[") and val.endswith("]")):
        # Quote unquoted keys or values if needed
        try:
            return json.loads(val)
        except Exception:
            pass
        try:
            # ast.literal_eval handles Python-like dicts/lists
            return ast.literal_eval(val)
        except Exception:
            # Fallback regex-based flow parser
            return _parse_flow(val)
    if re.fullmatch(r"-?[0-9]+", val):
        return int(val)
    if re.fullmatch(r"-?[0-9]+\.[0-9]+", val):
        return float(val)
    return val


def _parse_flow(val):
    val = val.strip()
    if val.startswith("{") and val.endswith("}"):
        inner = val[1:-1].strip()
        if not inner:
            return {}
        res = {}
        # Split on commas not inside quotes or brackets
        parts = _split_flow(inner)
        for part in parts:
            if ":" in part:
                k, v = part.split(":", 1)
                res[_parse_scalar(k)] = _parse_scalar(v)
        return res
    if val.startswith("[") and val.endswith("]"):
        inner = val[1:-1].strip()
        if not inner:
            return []
        parts = _split_flow(inner)
        return [_parse_scalar(p) for p in parts]
    return val


def _split_flow(s):
    tokens = []
    current = []
    depth = 0
    in_quotes = None
    for char in s:
        if in_quotes:
            current.append(char)
            if char == in_quotes:
                in_quotes = None
        elif char in ('"', "'"):
            in_quotes = char
            current.append(char)
        elif char in ("{", "["):
            depth += 1
            current.append(char)
        elif char in ("}", "]"):
            depth -= 1
            current.append(char)
        elif char == "," and depth == 0:
            tokens.append("".join(current).strip())
            current = []
        else:
            current.append(char)
    if current:
        tokens.append("".join(current).strip())
    return tokens


def safe_load(stream):
    if hasattr(stream, "read"):
        text = stream.read()
    else:
        text = str(stream)
    
    # Strip comments unless in quotes
    clean_lines = []
    for line in text.splitlines():
        # Strip trailing comment
        in_quote = None
        comment_idx = -1
        for i, ch in enumerate(line):
            if in_quote:
                if ch == in_quote:
                    in_quote = None
            elif ch in ('"', "'"):
                in_quote = ch
            elif ch == '#':
                comment_idx = i
                break
        if comment_idx != -1:
            line = line[:comment_idx]
        if line.strip():
            clean_lines.append(line)

    if not clean_lines:
        return {}

    def parse_block(lines, base_indent=0):
        if not lines:
            return None, 0
        
        # Check if list or dict
        first_line = lines[0]
        indent = len(first_line) - len(first_line.lstrip())
        trimmed = first_line.strip()

        if trimmed.startswith("- "):
            # Sequence
            result = []
            i = 0
            while i < len(lines):
                line = lines[i]
                cur_indent = len(line) - len(line.lstrip())
                if cur_indent < indent:
                    break
                t = line.strip()
                if t.startswith("- "):
                    item_text = t[2:].strip()
                    if item_text:
                        # Check if item_text is a mapping like "key: value"
                        colon_pos = -1
                        in_q = None
                        for idx, ch in enumerate(item_text):
                            if in_q:
                                if ch == in_q:
                                    in_q = None
                            elif ch in ('"', "'"):
                                in_q = ch
                            elif ch == ':' and idx > 0 and item_text[idx+1:idx+2] in (' ', ''):
                                colon_pos = idx
                                break
                        if colon_pos != -1:
                            k = item_text[:colon_pos].strip()
                            v = item_text[colon_pos+1:].strip()
                            val = {k: _parse_scalar(v)} if v else {k: None}
                        else:
                            val = _parse_scalar(item_text)
                        # Check if sub-lines belong to this item
                        sub_lines = []
                        j = i + 1
                        while j < len(lines):
                            next_indent = len(lines[j]) - len(lines[j].lstrip())
                            if next_indent > cur_indent and not lines[j].strip().startswith("- "):
                                sub_lines.append(lines[j])
                                j += 1
                            else:
                                break
                        if sub_lines and isinstance(val, dict):
                            sub_val, _ = parse_block(sub_lines, cur_indent + 2)
                            if isinstance(sub_val, dict):
                                val.update(sub_val)
                        result.append(val)
                        i = j if sub_lines else i + 1
                    else:
                        # Item starts on next line
                        j = i + 1
                        sub_lines = []
                        while j < len(lines):
                            next_indent = len(lines[j]) - len(lines[j].lstrip())
                            if next_indent > cur_indent:
                                sub_lines.append(lines[j])
                                j += 1
                            else:
                                break
                        sub_val, _ = parse_block(sub_lines, cur_indent + 2)
                        result.append(sub_val)
                        i = j
                else:
                    break
            return result, i
        else:
            # Mapping
            result = {}
            i = 0
            while i < len(lines):
                line = lines[i]
                cur_indent = len(line) - len(line.lstrip())
                if cur_indent < indent:
                    break
                t = line.strip()
                if ":" in t:
                    key, rest = t.split(":", 1)
                    key = key.strip()
                    rest = rest.strip()
                    if rest:
                        result[key] = _parse_scalar(rest)
                        i += 1
                    else:
                        # Sub-block
                        j = i + 1
                        sub_lines = []
                        while j < len(lines):
                            next_indent = len(lines[j]) - len(lines[j].lstrip())
                            if next_indent > cur_indent:
                                sub_lines.append(lines[j])
                                j += 1
                            else:
                                break
                        sub_val, _ = parse_block(sub_lines, cur_indent + 2)
                        result[key] = sub_val
                        i = j
                else:
                    i += 1
            return result, i

    res, _ = parse_block(clean_lines)
    return res
