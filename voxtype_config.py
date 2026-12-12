#!/usr/bin/env python3
import json
import os
import re
import sys

CONFIG_PATH = os.path.expanduser("~/.config/voxtype/config.toml")


def read_config():
    data = {
        "exists": os.path.exists(CONFIG_PATH),
        "engine": "whisper",
        "whisper_model": "base.en",
        "whisper_language": "en",
        "whisper_backend": "local",
    }
    if not data["exists"]:
        return data

    try:
        with open(CONFIG_PATH, "r", encoding="utf-8") as f:
            content = f.read()
    except OSError:
        return data

    section = ""
    for raw_line in content.splitlines():
        line = raw_line.split("#", 1)[0].strip()
        if not line:
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1].strip()
            continue
        if "=" not in line:
            continue
        k, v = [p.strip() for p in line.split("=", 1)]
        v = v.strip('"').strip("'")
        if section == "" and k == "engine":
            data["engine"] = v
        elif section == "whisper":
            if k == "model":
                data["whisper_model"] = v
            elif k == "language":
                data["whisper_language"] = v
            elif k == "backend":
                data["whisper_backend"] = v
    return data


def set_key(section, key, value):
    os.makedirs(os.path.dirname(CONFIG_PATH), exist_ok=True)
    lines = []
    if os.path.exists(CONFIG_PATH):
        with open(CONFIG_PATH, "r", encoding="utf-8") as f:
            lines = f.read().splitlines()

    new_line = f'{key} = "{value}"'
    current_section = ""
    section_found = (section == "")
    key_replaced = False
    out = []

    for line in lines:
        stripped = line.split("#", 1)[0].strip()
        if stripped.startswith("[") and stripped.endswith("]"):
            if current_section == section and not key_replaced:
                out.append(new_line)
                key_replaced = True
            current_section = stripped[1:-1].strip()
            if current_section == section:
                section_found = True
            out.append(line)
            continue

        if current_section == section and "=" in stripped:
            k = stripped.split("=", 1)[0].strip()
            if k == key:
                out.append(new_line)
                key_replaced = True
                continue
        out.append(line)

    if not key_replaced:
        if not section_found and section != "":
            if out and out[-1].strip() != "":
                out.append("")
            out.append(f"[{section}]")
        out.append(new_line)

    with open(CONFIG_PATH, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")


if __name__ == "__main__":
    if len(sys.argv) >= 2 and sys.argv[1] == "set" and len(sys.argv) == 5:
        set_key(sys.argv[2], sys.argv[3], sys.argv[4])
        print(json.dumps(read_config()))
    else:
        print(json.dumps(read_config()))
