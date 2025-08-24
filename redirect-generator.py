import json

# === CONFIG ===
SITE_NAME = "stalkerteam.pl"
TOPIC_ID_MAP_FILE = "topic_id_map.json"
POST_ID_MAP_FILE = "post_id_map.json"
OUTPUT_FILE = "old_to_new_redirects.conf"

# === LOAD DATA ===
with open(TOPIC_ID_MAP_FILE, "r", encoding="utf-8") as f:
    topic_id_map = json.load(f)

with open(POST_ID_MAP_FILE, "r", encoding="utf-8") as f:
    post_id_map = json.load(f)

# === GENERATE NGINX RULES ===
rules = []
rules.append("# Auto-generated redirects from old IPB URLs to Discourse\n")

# --- Post redirects ---
for old_post_id, mapping in post_id_map.items():
    new_post_id = mapping["post_id"]
    # Matches /topic/19824-some-slug/#comment-219818
    rules.append(
        f'rewrite ^/topic/\\d+-.*#comment-{old_post_id}$ /p/{new_post_id} permanent;'
    )


# --- Topic redirects ---
for old_topic_id, new_topic_id in topic_id_map.items():
    # Matches /topic/19824-some-slug or /topic/19824-some-slug/
    rules.append(
        f'rewrite ^/topic/{old_topic_id}-.*$ /t/{new_topic_id} permanent;'
    )

# === SAVE OUTPUT ===
with open(OUTPUT_FILE, "w", encoding="utf-8") as f:
    for rule in rules:
        f.write(rule + "\n")

print(f"Generated {len(rules)-1} redirects in {OUTPUT_FILE}")
