import json
import os
import re
import subprocess
from pathlib import Path
from tqdm import tqdm

# --- CONFIG ---
json_file = "found_files.json"  # path to your JSON file
dest_dir = Path("/home/piotrek/stalkerteam-r2/files/")
monthly_pattern = re.compile(r"monthly_\d{4}_\d{2}")

print("[INFO] Loading JSON mapping...")
with open(json_file, "r", encoding="utf-8") as f:
    data = json.load(f)

print(f"[INFO] Loaded {len(data)} file entries from {json_file}")

# --- STEP 1: Detect root backup directory ---
print("[INFO] Searching for backup root containing monthly_YYYY_MM directories...")
all_paths = [Path(p) for paths in data.values() for p in paths]
possible_roots = []

for path in all_paths:
    for parent in path.parents:
        if monthly_pattern.match(parent.name):
            root_candidate = parent.parent
            possible_roots.append(root_candidate)
            print(f"[DEBUG] Found monthly dir: {parent} -> root candidate: {root_candidate}")
            break

if not possible_roots:
    raise RuntimeError("[ERROR] No root directory containing monthly_YYYY_MM found.")

# Pick the shortest path (most likely the real root)
root_dir = min(possible_roots, key=lambda p: len(str(p)))
print(f"[INFO] Detected backup root: {root_dir}")

# --- STEP 2: Ensure destination exists ---
if not dest_dir.exists():
    print(f"[INFO] Creating destination directory: {dest_dir}")
    dest_dir.mkdir(parents=True, exist_ok=True)
else:
    print(f"[INFO] Destination directory already exists: {dest_dir}")
for x in tqdm(possible_roots):
    cmd = ["rsync", "-aP" ,"--ignore-existing", str(x) + "/", str(dest_dir)]
    print(cmd)
    subprocess.run(cmd)

# # --- STEP 3: Copy missing files ---
# copied_count = 0
# skipped_count = 0
# missing_count = 0

# for filename, paths in data.items():
#     dest_path = dest_dir / filename
#     if dest_path.exists():
#         print(f"[SKIP] Already exists: {dest_path}")
#         skipped_count += 1
#         continue

#     print(f"[INFO] Missing file: {filename} — searching backup paths...")
#     found_source = None
#     for p in paths:
#         src_path = Path(p)
#         if src_path.exists():
#             found_source = src_path
#             print(f"[DEBUG] Found source: {src_path}")
#             break
#         else:
#             print(f"[DEBUG] Not found: {src_path}")

#     if not found_source:
#         print(f"[WARN] {filename} not found in any listed paths.")
#         missing_count += 1
#         continue

#     print(f"[COPY] {found_source} -> {dest_path}")
#     subprocess.run(["rsync", "-ap", str(found_source), str(dest_path)])
#     copied_count += 1

# print(f"\n[SUMMARY] Copied: {copied_count}, Skipped: {skipped_count}, Missing: {missing_count}")
# print("[INFO] Done.")
