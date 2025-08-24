# frozen_string_literal: true

require "mysql2"
require "reverse_markdown"
require File.expand_path(File.dirname(__FILE__) + "/base.rb")

class ImportScripts::IPBoard4 < ImportScripts::Base
    BATCH_SIZE = 5000
    UPLOADS_DIR = "/shared/ipb-upload/"
    TABLE_PREFIX = ENV["TABLE_PREFIX"] || "ipb_"
    TOPIC_ID_MAP = {}
    POST_ID_MAP = {}
    REACTION_MAP = {
            1  => "heart",
            2  => "za_szczegolna_pomoc",
            6  => "dodatnia",
            7  => "negatywna",
            8  => "dzieki",
            9  => "pytanie",
            10 => "ekstra",
            11 => "klimatyczne",
            12 => "wazne"
        }

    SiteSetting.disable_emails = "non-staff"
    SiteSetting.disable_digest_emails = true

    def initialize
        super

        @client =
        Mysql2::Client.new(
            host: ENV["DB_HOST"] || "localhost",
            username: ENV["DB_USER"] || "root",
            password: ENV["DB_PW"],
            database: ENV["DB_NAME"],
        )

        @client.query("SET character_set_results = binary")
    end

    def execute
        # import_users
        # import_categories
        # import_topics
        # import_posts
        # save_jsons
        creat_reactions_json
        # import_tags
        # import_chat_messages
        # import_private_messages
        # # import_articles
    end

    def fetch_forum_moderators
        forum_moderators = mysql_query(<<~SQL)
            SELECT DISTINCT m.member_id
            FROM #{TABLE_PREFIX}core_members m
            LEFT JOIN #{TABLE_PREFIX}core_moderators modee ON m.member_id = modee.id
            WHERE modee.type = 'm';
        SQL

        forum_moderators.map { |row| row["member_id"].to_i }
    end

    def fetch_admins
        admin_rows = mysql_query(<<~SQL).to_a
            SELECT row_id, row_id_type FROM #{TABLE_PREFIX}core_admin_permission_rows;
        SQL

        group_admin_ids = []
        member_admin_ids = []

        admin_rows.each do |row|
            if row["row_id_type"] == "group"
                group_admin_ids << row["row_id"].to_i
            elsif row["row_id_type"] == "member"
                member_admin_ids << row["row_id"].to_i
            end
        end

        group_admin_users = mysql_query(<<~SQL)
            SELECT DISTINCT member_id FROM #{TABLE_PREFIX}core_members WHERE member_group_id IN (#{group_admin_ids.join(",")});
        SQL

        (group_admin_users.map { |row| row["member_id"].to_i } + member_admin_ids).uniq
    end

    def import_users
        puts "", "importing users..."

        last_user_id = -1

        # IPB
        about_me_column = "field_25"
        profile_sex = "field_5"
        profile_location = "field_6"
        profile_main_weapon = "field_14"
        profile_fraction = "field_15"
        profile_os = "field_16"
        profile_cpu = "field_17"
        profile_gpu = "field_18"
        profile_ram = "field_19"
        profile_ruble = "field_26"
        profile_suite = "field_35"
        profile_favorite_mods = "field_29"

        total_users = mysql_query("SELECT COUNT(*) count FROM #{TABLE_PREFIX}core_members").first["count"]
        moderator_ids = fetch_forum_moderators
        admin_ids = fetch_admins

        batches(BATCH_SIZE) do |offset|
            users = mysql_query(<<~SQL).to_a
                SELECT m.member_id AS id,
                    m.name,
                    m.email,
                    m.joined,
                    m.ip_address,
                    m.member_title AS title,
                    CASE 
                        WHEN m.bday_year IS NULL OR m.bday_year = 0 
                            OR m.bday_month IS NULL OR m.bday_month = 0 
                            OR m.bday_day IS NULL OR m.bday_day = 0 
                        THEN NULL 
                        ELSE CONCAT(m.bday_year, '-', LPAD(m.bday_month, 2, '0'), '-', LPAD(m.bday_day, 2, '0')) 
                    END AS date_of_birth,
                    m.last_activity,
                    m.temp_ban AS member_banned,
                    m.member_group_id,
                    NULLIF(p.#{about_me_column}, '')        AS pp_about_me,
                    NULLIF(p.#{profile_sex}, '')            AS pp_sex,
                    NULLIF(p.#{profile_location}, '')       AS pp_location,
                    NULLIF(p.#{profile_main_weapon}, '')    AS pp_main_weapon,
                    NULLIF(p.#{profile_fraction}, '')       AS pp_fraction,
                    NULLIF(p.#{profile_os}, '')             AS pp_os,
                    NULLIF(p.#{profile_cpu}, '')            AS pp_cpu,
                    NULLIF(p.#{profile_gpu}, '')            AS pp_gpu,
                    NULLIF(p.#{profile_ram}, '')            AS pp_ram,
                    NULLIF(p.#{profile_ruble}, '')          AS pp_ruble,
                    NULLIF(p.#{profile_suite}, '')          AS pp_suite,
                    NULLIF(p.#{profile_favorite_mods}, '')  AS pp_mods,
                    m.pp_main_photo
                FROM #{TABLE_PREFIX}core_members AS m
                LEFT JOIN #{TABLE_PREFIX}core_pfields_content AS p ON m.member_id = p.member_id
                WHERE m.member_id > #{last_user_id}
                ORDER BY m.member_id
                LIMIT #{BATCH_SIZE}
            SQL

            break if users.empty?

            last_user_id = users.last["id"] || last_user_id if users.any?

            create_users(users, total: total_users, offset: offset) do |u|
                next if user_id_from_imported_user_id(u["id"])

                %W[name email title pp_about_me].each do |k|
                    u[k]&.encode!("utf-8", "utf-8", invalid: :replace, undef: :replace, replace: "")
                end
                next if u["name"].blank? || !Email.is_valid?(u["email"])

                is_moderator = moderator_ids.include?(u["id"].to_i)
                is_admin = admin_ids.include?(u["id"].to_i)


                # Ulubione mody (opcjonalne) - 2
                # Płeć (opcjonalne) - 3
                # Ruble (opcjonalne) - 5
                # Frakcja (opcjonalne) - 6
                # Broń główna (opcjonalne) - 7
                # Kombinezon główny (opcjonalne) - 8
                # System operacyjny (opcjonalne) - 9
                # Procesor (opcjonalne) - 10
                # Karta graficzna (opcjonalne) - 11
                # Pamięć RAM (opcjonalne) - 12
                
                date_of_birth =
                begin
                    Date.parse(u["date_of_birth"]) if u["date_of_birth"].present?
                rescue ArgumentError
                    nil
                end

                {
                    id: u["id"],
                    username: u["name"],
                    email: u["email"],
                    created_at: Time.zone.at(u["joined"]),
                    registration_ip_address: u["ip_address"],
                    title: CGI.unescapeHTML(u["title"].presence || ""),
                    date_of_birth: date_of_birth,
                    last_seen_at: Time.zone.at(u["last_activity"]),
                    admin: is_admin,
                    moderator: is_moderator,
                    bio_raw: clean_up(u["pp_about_me"]),
                    location: u['field_6'],
                    post_create_action:
                        proc do |new_user|
                            new_user.custom_fields["user_field_2"] = u["pp_mods"]
                            new_user.custom_fields["user_field_3"] = u["pp_sex"]
                            new_user.custom_fields["user_field_5"] = u["pp_ruble"]
                            new_user.custom_fields["user_field_6"] = u["pp_fraction"]
                            new_user.custom_fields["user_field_7"] = u["pp_main_weapon"]
                            new_user.custom_fields["user_field_8"] = u["pp_suite"]
                            new_user.custom_fields["user_field_9"] = u["pp_os"]
                            new_user.custom_fields["user_field_10"] = u["pp_cpu"]
                            new_user.custom_fields["user_field_11"] = u["pp_gpu"]
                            new_user.custom_fields["user_field_12"] = u["pp_ram"]
                            new_user.save!
                            if u["member_banned"] == 1
                                new_user.update(suspended_at: DateTime.now, suspended_till: 100.years.from_now)
                            elsif u["pp_main_photo"].present?
                                path = File.join(UPLOADS_DIR, u["pp_main_photo"])
                                
                                if File.exist?(path)
                                    begin
                                        upload = create_upload(new_user.id, path, File.basename(path))
                                        if upload.persisted?
                                            new_user.create_user_avatar
                                            new_user.user_avatar.update(custom_upload_id: upload.id)
                                            new_user.update(uploaded_avatar_id: upload.id)
                                        end
                                    rescue StandardError => e
                                        puts "Failed to upload avatar for user #{u["id"]}: #{e.message}"
                                    end
                                end
                            end
                        end,
                }   
            end
        end
    end

    def import_categories
        puts "", "importing categories..."
        categories = mysql_query(<<~SQL).to_a
            SELECT 
                f.id AS id,
                CASE 
                    WHEN p.parent_id = -1 THEN -1
                    ELSE f.parent_id
                END AS parent_id,
                f.position AS position,
                parent_lang.word_default AS category_name,
                desc_lang.word_default AS description
            FROM #{TABLE_PREFIX}forums_forums f
            JOIN #{TABLE_PREFIX}core_sys_lang_words parent_lang 
                ON parent_lang.word_key = CONCAT('forums_forum_', f.id)
            JOIN #{TABLE_PREFIX}core_sys_lang_words desc_lang 
                ON desc_lang.word_key = CONCAT('forums_forum_', f.id, '_desc')
            LEFT JOIN #{TABLE_PREFIX}forums_forums p
                ON f.parent_id = p.id
            WHERE f.parent_id != -1
        SQL

        parent_categories = categories.select { |c| c["parent_id"] == -1 }
        child_categories = categories.select { |c| c["parent_id"] != -1 }
    
        create_categories(parent_categories) do |c|
        next if category_id_from_imported_category_id(c["id"])
        {
            id: c["id"],
            name: c["category_name"].encode("utf-8", "utf-8"),
            description: clean_up(c["description"]),
            position: c["position"],
        }
        end
    
        create_categories(child_categories) do |c|
        next if category_id_from_imported_category_id(c["id"])
        {
            id: c["id"],
            parent_category_id: category_id_from_imported_category_id(c["parent_id"]),
            name: c["category_name"].encode("utf-8", "utf-8"),
            description: clean_up(c["description"]),
            position: c["position"],
        }
        end
    end

    def save_jsons
        File.open("topic_id_map.json", "w") do |f|
        f.write(JSON.pretty_generate(TOPIC_ID_MAP))
        end

        File.open("post_id_map.json", "w") do |f|
        f.write(JSON.pretty_generate(POST_ID_MAP))
        end

        puts "Saved topic_id_map.json and post_id_map.json"
    end    
    
    def import_topics
        puts "", "importing topics..."
    
        last_topic_id = -1
        total_topics = mysql_query(<<~SQL).first["count"]
            SELECT COUNT(*) AS count
            FROM #{TABLE_PREFIX}forums_topics t
            JOIN #{TABLE_PREFIX}forums_posts p ON t.tid = p.topic_id
            WHERE t.topic_close_time = 0
            AND p.pdelete_time = 0
            AND p.new_topic = 1
            AND t.approved = 1
            AND p.queued = 0
        SQL

        puts "Total topics to be imported: #{total_topics}"

        batches(BATCH_SIZE) do |offset|
            topics = mysql_query(<<~SQL).to_a
                SELECT t.tid AS id, t.title, t.state, t.starter_id, t.start_date, t.views, t.forum_id, t.pinned, p.post
                FROM #{TABLE_PREFIX}forums_topics t
                JOIN #{TABLE_PREFIX}forums_posts p ON t.tid = p.topic_id
                WHERE t.topic_close_time = 0
                AND p.pdelete_time = 0
                AND p.new_topic = 1
                AND t.approved = 1
                AND p.queued = 0
                AND tid > #{last_topic_id}
                ORDER BY t.tid
                LIMIT #{BATCH_SIZE}
            SQL

            break if topics.empty?

            last_topic_id = topics[-1]["id"]

            create_posts(topics, total: total_topics, offset: offset) do |t|
                next if post_id_from_imported_post_id("t-#{t["id"]}")
                
                created_at = Time.zone.at(t["start_date"])
                user_id = user_id_from_imported_user_id(t["starter_id"])
                
                if user_id.nil?
                    puts "Importing topic as created by guest#{t["id"]} - User ID #{t['starter_id']} not found"
                    user_id = 2
                end
                {
                    id: "t-#{t["id"]}",
                    title: CGI.unescapeHTML(t["title"].encode("utf-8", "utf-8")),
                    user_id: user_id,
                    created_at: created_at,
                    views: t["views"],
                    category: category_id_from_imported_category_id(t["forum_id"]),
                    pinned_at: t["pinned"] == 1 ? created_at : nil,
                    raw: clean_up(t["post"], user_id),
                    closed: t["state"] != "open",
                    post_create_action: proc do |new_topic_first_post|
                        new_topic = new_topic_first_post.topic
                        TOPIC_ID_MAP[t["id"]] = new_topic.id
                        POST_ID_MAP[t["id"]]  = {
                            post_id: new_topic.id,
                            topic_id: new_topic_first_post.id
                        }
                    end
                }
            end
        end
    end

    def import_posts
        puts "", "importing posts..."
    
        last_post_id = -1
        total_posts = mysql_query(<<~SQL).first["count"]
            SELECT COUNT(*) AS count
            FROM #{TABLE_PREFIX}forums_posts
            WHERE new_topic = 0
                AND pdelete_time = 0
                AND queued = 0
        SQL

        puts "Total posts to be imported: #{total_posts}"
    
        batches(BATCH_SIZE) do |offset|
            posts = mysql_query(<<~SQL).to_a
                SELECT pid AS id, author_id, post_date, post, topic_id
                FROM #{TABLE_PREFIX}forums_posts
                WHERE new_topic = 0
                AND pdelete_time = 0
                AND queued = 0
                AND pid > #{last_post_id}
                ORDER BY pid
                LIMIT #{BATCH_SIZE}
            SQL
    
            break if posts.empty?
    
            last_post_id = posts[-1]["id"]
    
            create_posts(posts, total: total_posts, offset: offset) do |p|
                next if post_id_from_imported_post_id(p["id"])
                
                topic = topic_lookup_from_imported_post_id("t-#{p["topic_id"]}")
                if topic.nil?
                    puts "Skipping post #{p["id"]} - Topic ID #{p["topic_id"]} not found"
                    next
                end

                user_id = user_id_from_imported_user_id(p["author_id"])

                if user_id.nil?
                    puts "Skipping post #{p["id"]} - User ID #{p["author_id"]} not found"
                    user_id = 2
                end
    
                {
                    id: p["id"],
                    user_id: user_id,
                    created_at: Time.zone.at(p["post_date"]),
                    raw: clean_up(p["post"], user_id),
                    topic_id: topic[:topic_id],
                    post_create_action: proc do |new_post|
                        POST_ID_MAP[p["id"]]  = {
                            post_id: new_post.id,
                            topic_id: new_post.topic_id
                        }
                    end
                }
            end
        end
    end

    def import_chat_messages
        puts "", "importing chat messages into General channel..."

        # Find the existing General channel
        general_channel = Chat::Channel.find_by(name: "General")
        if general_channel.nil?
            puts "General channel not found, skipping chat import"
            return
        end

        last_id = -1
        total_messages = mysql_query("SELECT COUNT(*) count FROM #{TABLE_PREFIX}bimchatbox_chat").first["count"]

        # Disable real-time events during import
        #Chat::Publisher.off!

        batches(BATCH_SIZE) do |offset|
            messages = mysql_query(<<-SQL).to_a
                SELECT id, user, chat, time
                FROM #{TABLE_PREFIX}bimchatbox_chat
                WHERE id > #{last_id}
                ORDER BY id
                LIMIT #{BATCH_SIZE}
            SQL

            break if messages.empty?
            last_id = messages[-1]["id"]

            messages.each do |m|
                user_id = user_id_from_imported_user_id(m["user"])
                next unless user_id

                raw = clean_up(m["chat"], user_id)
                next if raw.blank?

                # Create chat message
                message = Chat::Message.create!(
                    chat_channel: general_channel,
                    user_id: user_id,
                    message: raw,
                    cooked: PrettyText.cook(raw),
                    created_at: Time.zone.at(m["time"]),
                    updated_at: Time.zone.at(m["time"])
                )

                # Update channel metadata
        #        if message.created_at > (general_channel.last_message_sent_at || Time.at(0))
        #            general_channel.update!(
        #                last_message_id: message.id,
        #                last_message_sent_at: message.created_at
        #            )
        #        end

                # Create membership
         #       membership = Chat::UserChatChannelMembership.find_or_initialize_by(
          #          user_id: user_id,
          #          chat_channel_id: general_channel.id
          #      )
           #     membership.update!(
           #         following: true,
            #        last_read_message_id: message.id,
            #        unread_count: 0
            #    )
            end
        end

        # Update user count after all messages are imported
        general_channel.update!(
            user_count: Chat::UserChatChannelMembership.where(
                chat_channel_id: general_channel.id
            ).count
        )

        # Re-enable real-time events
        Chat::Publisher.on!

        puts "Imported #{total_messages} chat messages into the General channel."
    end

    def import_private_messages
        puts "", "importing private messages..."

        last_topic_id = -1
        total_topics = mysql_query(<<~SQL).first["count"]
            SELECT COUNT(DISTINCT mt_id) count
            FROM #{TABLE_PREFIX}core_message_topics
        SQL

        puts "Total PM conversations: #{total_topics}"

        batches(BATCH_SIZE) do |offset|
            topics = mysql_query(<<~SQL).to_a
                SELECT mt_id AS id, mt_title AS title, mt_starter_id AS starter_id,
                    mt_start_time AS start_time
                FROM #{TABLE_PREFIX}core_message_topics
                WHERE mt_id > #{last_topic_id}
                ORDER BY mt_id
                LIMIT #{BATCH_SIZE}
            SQL

            break if topics.empty?
            last_topic_id = topics[-1]["id"]

            topics.each do |topic|
                # Get all participants
                participants = mysql_query(<<~SQL).to_a
                    SELECT map_user_id AS user_id
                    FROM #{TABLE_PREFIX}core_message_topic_user_map
                    WHERE map_topic_id = #{topic["id"]}
                    AND map_user_active = 1
                    AND map_left_time = 0
                SQL

                user_ids = participants.map { |p| p["user_id"] }
                                        .map { |id| user_id_from_imported_user_id(id) }
                                        .compact
                user_ids << user_id_from_imported_user_id(topic["starter_id"])
                user_ids.uniq!

                # Skip if less than 2 participants
                if user_ids.size < 2
                    puts "Skipping PM #{topic["id"]} with only #{user_ids.size} participants"
                    next
                end

                # Get all messages in chronological order
                messages = mysql_query(<<~SQL).to_a
                    SELECT msg_id AS id, msg_author_id AS author_id,
                        msg_date AS post_date, msg_post AS raw
                    FROM #{TABLE_PREFIX}core_message_posts
                    WHERE msg_topic_id = #{topic["id"]}
                    ORDER BY msg_date
                SQL

                # Create PM topic with first message
                first_message = messages.shift
                next unless first_message

                starter_id = user_id_from_imported_user_id(first_message["author_id"])
                next unless starter_id

                target_usernames = User.where(id: user_ids - [starter_id]).pluck(:username).join(",")

                begin
                    first_post = PostCreator.create!(
                        User.find(starter_id),
                        title: topic["title"].presence || "Private Message",
                        raw: clean_up(first_message["raw"], starter_id),
                        archetype: Archetype.private_message,
                        created_at: Time.zone.at(first_message["post_date"]),
                        target_usernames: target_usernames,
                        skip_validations: true
                    )

                    topic_id = first_post.topic_id
                    puts "Created PM topic #{topic["id"]} as #{topic_id}"

                    # Import replies
                    messages.each do |message|
                        author_id = user_id_from_imported_user_id(message["author_id"])
                        next unless author_id

                        next if author_id == starter_id && messages.size > 1

                        PostCreator.create!(
                            User.find(author_id),
                            topic_id: topic_id,
                            raw: clean_up(message["raw"], author_id),
                            created_at: Time.zone.at(message["post_date"]),
                            skip_validations: true
                        )
                    end
                rescue => e
                    puts "Failed to import PM #{topic["id"]}: #{e.message}"
                end
            end
        end
    end


    def import_reactions
        puts "", "importing post reactions"
        last_id = -1
        RateLimiter.disable

        batches(BATCH_SIZE) do |offset|
            reactions = mysql_query(<<~SQL).to_a
            SELECT ri.id,
                    ri.member_id AS old_user_id,
                    ri.type_id AS old_post_id,
                    ri.reaction AS reaction_id
            FROM #{TABLE_PREFIX}core_reputation_index ri
            WHERE ri.id > #{last_id}
            ORDER BY ri.id
            LIMIT #{BATCH_SIZE}
            SQL

            break if reactions.empty?
            last_id = reactions[-1]["id"]

            reactions.each do |r|
            unless (user_id = user_id_from_imported_user_id(r["old_user_id"]))
                puts "Skipping reaction #{r["id"]}: no mapped user for old user_id #{r["old_user_id"]}"
                next
            end

            unless (post_id = post_id_from_imported_post_id(r["old_post_id"]))
                puts "Skipping reaction #{r["id"]}: no mapped post for old post_id #{r["old_post_id"]}"
                next
            end

            user = User.find_by(id: user_id)
            unless user
                puts "Skipping reaction #{r["id"]}: Discourse user #{user_id} not found"
                next
            end

            post = Post.find_by(id: post_id)
            unless post
                puts "Skipping reaction #{r["id"]}: Discourse post #{post_id} not found"
                next
            end

            emoji = REACTION_MAP[r["reaction_id"]] || "thumbsup"

            begin
                DiscourseReactions::ReactionManager
                .new(reaction_value: emoji, user: user, post: post)
                .toggle!
                # .new(user, post)
                # .toggle_reaction(emoji)
            rescue StandardError => e
                puts "Error importing reaction #{r["reaction_id"]} (#{emoji}) for old post #{r["old_post_id"]} by old user #{r["old_user_id"]}: #{e.message}"
            end
            end
        end

        RateLimiter.enable
    end

   def creat_reactions_json
        require 'json'

        puts "", "collecting post reactions into JSON"
        last_id = -1
        RateLimiter.disable

        # Load fallback map of old first post IDs -> new Discourse post IDs
        first_post_map = {}
        json_path = "first_post_id_map.json"
        unless File.exist?(json_path)
            puts "Error: #{json_path} not found. Exiting."
            exit(1)
        end

        first_post_map = JSON.parse(File.read(json_path))
        if first_post_map.empty?
            puts "Error: #{json_path} is empty. Exiting."
            exit(1)
        end

        # Hash to store reactions in the format:
        # { post_id => [ { user_id: X, emoji: "emoji" }, ... ] }
        reactions_map = Hash.new { |h, k| h[k] = [] }

        batches(BATCH_SIZE) do |offset|
            reactions = mysql_query(<<~SQL).to_a
            SELECT ri.id,
                    ri.member_id AS old_user_id,
                    ri.type_id AS old_post_id,
                    ri.reaction AS reaction_id
            FROM #{TABLE_PREFIX}core_reputation_index ri
            WHERE ri.id > #{last_id}
            ORDER BY ri.id
            LIMIT #{BATCH_SIZE}
            SQL

            break if reactions.empty?
            last_id = reactions[-1]["id"]

            reactions.each do |r|
                # Map old user ID to new Discourse user ID
                user_id = user_id_from_imported_user_id(r["old_user_id"])

                # Map old post ID to new Discourse post ID
                post_id = post_id_from_imported_post_id(r["old_post_id"])
                if !post_id && first_post_map[r["old_post_id"].to_s]
                    post_id = first_post_map[r["old_post_id"].to_s]
                    puts "Fallback used for old post #{r["old_post_id"]} => new post #{post_id}"
                end

                unless user_id && post_id
                    puts "Error: User id user_id: #{user_id} post_id: #{post_id}"
                    puts "Skipping reaction #{r["id"]}: user or post not found"
                    next
                end

                user = User.find_by(id: user_id)
                post = Post.find_by(id: post_id)

                unless user && post
                    puts "Skipping reaction #{r["id"]}: Discourse user/post missing"
                    next
                end

                emoji = REACTION_MAP[r["reaction_id"]] || "thumbsup"

                # Add to reactions map
                reactions_map[post_id] << {
                    user_id: user_id,
                    emoji: emoji,
                    old_user_id: r["old_user_id"],
                    old_post_id: r["old_post_id"]
                }
                end
            end

        # Write reactions_map to JSON file
        File.open("post_reactions.json", "w") do |f|
            f.write(JSON.pretty_generate(reactions_map))
        end

        RateLimiter.enable
            puts "Saved post_reactions.json with #{reactions_map.size} posts"
        end



    def export_first_post_id_map
        # During my main import don't write ids of first post in topic. This will create list of it.
        puts "Collecting first post mapping..."

        first_post_map = {}

        # Fetch all old topics with their first post IDs
        topics = mysql_query(<<~SQL).to_a
            SELECT tid AS old_topic_id, topic_firstpost AS old_first_post_id
            FROM #{TABLE_PREFIX}forums_topics
            WHERE topic_firstpost IS NOT NULL
        SQL

        topics.each do |t|
            old_topic_id = t["old_topic_id"]
            old_first_post_id = t["old_first_post_id"]

            # Look up the imported Discourse topic
            topic_data = topic_lookup_from_imported_post_id("t-#{old_topic_id}")
            next unless topic_data # skip if topic wasn’t imported

            discourse_topic_id = topic_data[:topic_id]
            first_post = Topic.find_by(id: discourse_topic_id)&.first_post
            next unless first_post # skip if topic exists but no posts

            # Add mapping: old first post ID => new Discourse post ID
            first_post_map[old_first_post_id] = first_post.id
        end

        # Save JSON file
        File.open("first_post_id_map.json", "w") do |f|
            f.write(JSON.pretty_generate(first_post_map))
        end

        puts "Saved first_post_id_map.json with #{first_post_map.size} entries"
    end


    def import_likes
        puts "", "importing post likes"
        last_id = -1
        RateLimiter.disable

        batches(BATCH_SIZE) do |offset|
            likes = mysql_query(<<-SQL).to_a
                SELECT id, member_id AS user_id, type_id AS post_id, rep_date AS created_at
                FROM #{TABLE_PREFIX}core_reputation_index
                WHERE rep_rating = 1
                AND id > #{last_id}
                ORDER BY id
                LIMIT #{BATCH_SIZE}
            SQL

            break if likes.empty?

            last_id = likes[-1]["id"]
        
            likes.each do |like|
                user_id = user_id_from_imported_user_id(like["user_id"])
                next unless user_id

                post_id = post_id_from_imported_post_id(like["post_id"])
                next unless post_id

                user = User.find_by(id: user_id)
                next unless user

                post = Post.find_by(id: post_id)
                next unless post

                next if PostAction.exists?(user_id: user_id, post_id: post_id, post_action_type_id: 2)

                begin
                    PostActionCreator.like(user,post)

                rescue StandardError => e
                    puts "Error importing like for post #{like["post_id"]} by user #{like["user_id"]}: #{e.message}"
                end
            end
        end
        RateLimiter.enable
    end

    def import_tags
        puts "", "importing tags..."
        
        SiteSetting.tagging_enabled = true
        SiteSetting.max_tags_per_topic = 100

        last_topic_id = -1

        batches(BATCH_SIZE) do |offset|
            tags = mysql_query(<<~SQL).to_a
                SELECT 
                    t.tag_meta_id AS topic_id, 
                    GROUP_CONCAT(LOWER(TRIM(t.tag_text)) ORDER BY t.tag_id SEPARATOR ', ') AS tags
                FROM #{TABLE_PREFIX}core_tags t
                LEFT JOIN #{TABLE_PREFIX}forums_topics ft ON t.tag_meta_id = ft.tid
                WHERE t.tag_meta_app = 'forums'
                AND tid > #{last_topic_id}
                GROUP BY t.tag_meta_id
                ORDER BY topic_id
                LIMIT #{BATCH_SIZE}
            SQL

            break if tags.empty?

            last_topic_id = tags[-1]["topic_id"]
        
            tags.each do |tag|
                topic = topic_lookup_from_imported_post_id("t-#{tag["topic_id"]}")

                if topic.is_a?(Hash) && topic[:topic_id]
                    topic = Topic.find_by(id: topic[:topic_id])
                end

                if topic.is_a?(Topic)

                    tag_names = tag["tags"].encode("utf-8", "utf-8", invalid: :replace, undef: :replace, replace: "")
                                    .split(",").map(&:strip).reject(&:empty?)
                
                    if tag_names.any?
                        DiscourseTagging.tag_topic_by_names(topic, staff_guardian, tag_names)
                    end
                end
            end
        end
    end

    def import_chat_messages
        puts "", "importing chat messages into General channel..."
        
        # Find the existing General channel
        general_channel = Chat::Channel.find_by(name: "General")
        if general_channel.nil?
            puts "General channel not found, skipping chat import"
            return
        end

        last_id = -1
        total_messages = mysql_query("SELECT COUNT(*) count FROM #{TABLE_PREFIX}bimchatbox_chat").first["count"]
        
        # # Disable real-time events during import
        # Chat::Publisher.off!

        batches(BATCH_SIZE) do |offset|
            messages = mysql_query(<<-SQL).to_a
                SELECT id, user, chat, time
                FROM #{TABLE_PREFIX}bimchatbox_chat
                WHERE id > #{last_id}
                ORDER BY id
                LIMIT #{BATCH_SIZE}
            SQL

            break if messages.empty?
            last_id = messages[-1]["id"]
            
            messages.each do |m|
                user_id = user_id_from_imported_user_id(m["user"])
                next unless user_id
                
                raw = clean_up(m["chat"], user_id)
                next if raw.blank?
                
                # Create chat message
                message = Chat::Message.create!(
                    chat_channel: general_channel,
                    user_id: user_id,
                    message: raw,
                    cooked: PrettyText.cook(raw),
                    created_at: Time.zone.at(m["time"]),
                    updated_at: Time.zone.at(m["time"])
                )
                
                # # Update channel metadata
                # if message.created_at > (general_channel.last_message_sent_at || Time.at(0))
                #     general_channel.update!(
                #         last_message_id: message.id,
                #         last_message_sent_at: message.created_at
                #     )
                # end
                
                # # Create membership
                # membership = Chat::UserChatChannelMembership.find_or_initialize_by(
                #     user_id: user_id,
                #     chat_channel_id: general_channel.id
                # )
                # membership.update!(
                #     following: true,
                #     last_read_message_id: message.id,
                #     unread_count: 0
                # )
            end
        end
        
        # Update user count after all messages are imported
        general_channel.update!(
            user_count: Chat::UserChatChannelMembership.where(
                chat_channel_id: general_channel.id
            ).count
        )
        
        # # Re-enable real-time events
        # Chat::Publisher.on!
        
        puts "Imported #{total_messages} chat messages into the General channel."
    end

    def import_articles
        puts "", "importing articles..."
    
        last_article_id = -1
        total_articles = mysql_query(<<~SQL).first["count"]
            SELECT COUNT(*) AS count
            FROM #{TABLE_PREFIX}cms_custom_database_1
            WHERE record_locked = 0
        SQL

        puts "Total articles to be imported: #{total_articles}"
        articles_category_id = Category.find_by(name: "articles")&.id

        puts "First create a category named articles" if articles_category_id.nil?
        return if articles_category_id.nil?


        batches(BATCH_SIZE) do |offset|
            articles = mysql_query(<<~SQL).to_a
                SELECT primary_id_field AS id, field_1 AS title, member_id, record_publish_date, record_views AS views,
                CONCAT(field_2, '<br><br><hr><br><br>', field_3) AS post
                FROM #{TABLE_PREFIX}cms_custom_database_1
                WHERE record_locked = 0
                AND primary_id_field > #{last_article_id}
                ORDER BY primary_id_field
                LIMIT #{BATCH_SIZE}
            SQL

            break if articles.empty?

            last_article_id = articles[-1]["id"]

            create_posts(articles, total: total_articles, offset: offset) do |t|
                next if post_id_from_imported_post_id("a-#{t["id"]}")
                
                created_at = Time.zone.at(t["record_publish_date"])
                user_id = user_id_from_imported_user_id(t["member_id"])
                
                if user_id.nil?
                    puts "Skipping article #{t["id"]} - User ID #{t['member_id']} not found"
                    user_id = 2
                end

                {
                    id: "a-#{t["id"]}",
                    title: CGI.unescapeHTML(t["title"].encode("utf-8", "utf-8")),
                    user_id: user_id,
                    created_at: created_at,
                    views: t["views"],
                    category: articles_category_id,
                    raw: clean_up(t["post"], user_id)
                }
            end
        end
    end

    def staff_guardian
        @_staff_guardian ||= Guardian.new(Discourse.system_user)
    end

    def clean_up(raw, user_id = -1)
        return if raw.nil?

        raw.encode!("utf-8", "utf-8", invalid: :replace, undef: :replace, replace: "")

        begin
            raw.encode!("utf-8", "utf-8", invalid: :replace, undef: :replace, replace: "")
            Regexp.timeout = 5
            raw.gsub!(%r{<(.+)>&nbsp;</\1>}, "\n\n")
    
        rescue Regexp::TimeoutError => e
            puts "Regex Timeout Error while processing text: #{raw[0..100]}..."
            return
        end
      
        doc = Nokogiri::HTML5.fragment(raw)

        doc.css("div.ipsSpoiler").each do |spoiler_div|
            title_el   = spoiler_div.at_css('.ipsSpoiler_header span')
            title_text = title_el&.text&.strip || 'Spoiler'
            content_el = spoiler_div.at_css('.ipsSpoiler_contents')
            if content_el.nil?
              imported_cid = spoiler_div['data-cid']
              post_id = imported_cid && post_id_from_imported_post_id(imported_cid)
              puts "⚠️  #{Time.now.iso8601} — Missing .ipsSpoiler_contents for spoiler “#{title_text}”. Skipping. Post ID: #{post_id || 'unknown'} (imported CID: #{imported_cid || 'none'})"
              next
            end
          
            details_block = <<~BB.chomp
              [details=#{title_text}]
              #{content_el.inner_html}
              [/details]
            BB
            spoiler_div.replace(details_block)
          end


        doc.css("blockquote.ipsBlockquote").each do |bq|
          post_id = post_id_from_imported_post_id(bq["data-cid"])
          if post = Post.find_by(id: post_id)
            bq.replace %{<br>[quote="#{post.user.username},post:#{post.post_number},topic:#{post.topic_id}"]\n#{bq.inner_html}\n[/quote]<br>}
          end
        end

        doc.css("a").each do |a|
            href = a["href"].to_s
            img = a.previous_element if a.previous_element&.name == "img"
            
            if href.start_with?("<___base_url___>/index.php?app=core&module=attach")
                if (match_data = href.match(/attach_id=(\d+)/))
                    attach_id = match_data[1].to_i
                    result = mysql_query("SELECT attach_file, attach_location FROM #{TABLE_PREFIX}core_attachments WHERE attach_id = #{attach_id}").first
        
                    if result
                        original_path = File.join(UPLOADS_DIR, result["attach_location"])
                        directory = File.dirname(original_path)
                        filename = result["attach_file"].encode("UTF-8", invalid: :replace, undef: :replace, replace: "")

                        extname = File.extname(result["attach_location"])
                        basename = File.basename(result["attach_location"], extname)

                        new_filename = filename if File.extname(filename).length > 1
                        new_filename ||= "#{filename}#{extname}"
                        new_path = File.join(directory, new_filename)

                        if File.exist?(original_path) && !File.exist?(new_path)
                            File.rename(original_path, new_path)
                        end
        
                        if File.exist?(new_path)
                            begin
                                upload = create_upload(user_id, new_path, new_filename)
                                if upload&.persisted?
                                    new_url = html_for_upload(upload, new_filename)
                                    if img
                                        img.replace(new_url)
                                        img.remove_attribute("data-src")
                                        a.remove
                                    else
                                        a.replace("![#{new_filename}](#{new_url})")
                                    end
                                end
                            rescue StandardError => e
                                puts "Error processing attachment link: #{e.message}"
                            end
                        end
                    end
                end
            elsif (match_data = a["href"]&.match(%r{/attachment\.php\?id=(\d+)}))
                attach_id = match_data[1].to_i
        
                result = mysql_query("SELECT attach_file, attach_location FROM #{TABLE_PREFIX}core_attachments WHERE attach_id = #{attach_id}").first
                if result
                    original_path = File.join(UPLOADS_DIR, result["attach_location"])
                    directory = File.dirname(original_path)
                    filename = result["attach_file"].encode("UTF-8", invalid: :replace, undef: :replace, replace: "")

                    extname = File.extname(result["attach_location"])
                    basename = File.basename(result["attach_location"], extname)

                    new_filename = filename if File.extname(filename).length > 1
                    new_filename ||= "#{filename}#{extname}"
                    new_path = File.join(directory, new_filename)

                    if File.exist?(original_path) && !File.exist?(new_path)
                        File.rename(original_path, new_path)
                    end

                    if File.exist?(new_path)
                        begin
                            upload = create_upload(user_id, new_path, new_filename)
                            if upload&.persisted?
                                new_url = html_for_upload(upload, new_filename)
                                a.replace(new_url)
                            end
                            rescue StandardError => e
                        end
                    end
                end
            elsif(a["href"].to_s.start_with?("<fileStore.core_Attachment>/"))
                filename = File.basename(a["href"].to_s).encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
                extracted_path = a["href"].to_s.sub("<fileStore.core_Attachment>/", "")
                path = File.join(UPLOADS_DIR, extracted_path)
                if File.exist?(path)
                    begin
                        upload = create_upload(user_id, path, filename)
                        if upload&.persisted?
                            new_url = html_for_upload(upload, filename)
                            a.replace(new_url)
                        end
                    rescue StandardError => e
                    end
                end
            elsif(a["href"].to_s.start_with?("<"))
                a.remove
            end
        end

        doc.css("img").each do |img|
            img["src"] = img["data-src"]
            img.remove_attribute("data-src")
            if img["src"]&.match(%r{/uploads/imageproxy/([^/]+)$})
                filename = $1
                path = File.join(UPLOADS_DIR, "imageproxy", filename)

                if File.exist?(path)
                    begin
                        upload = create_upload(user_id, path, filename)
                        if upload&.persisted?
                            image_url = html_for_upload(upload, filename)
                            img.replace(image_url)
                        end
                    rescue StandardError => e
                    end
                end
            elsif img["src"].to_s.start_with?("<fileStore.core_Attachment>/")
                filename = File.basename(img["src"].to_s).encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
                extracted_path = img["src"].to_s.sub("<fileStore.core_Attachment>/", "")
                path = File.join(UPLOADS_DIR, extracted_path)

                if File.exist?(path)
                    begin
                        upload = create_upload(user_id, path, filename)
                        if upload&.persisted?
                            image_url = html_for_upload(upload, filename)
                            img.replace(image_url)
                        end
                    rescue StandardError => e
                        puts "Error processing emoticon upload: #{e.message}"
                    end
                else
                    puts "File not found: #{path}"
                end       
            elsif img["src"]&.match(%r{^uploads/emoticons/(.+)$})
                filename = $1.encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
                path = File.join(UPLOADS_DIR, "emoticons", filename)
        
                if File.exist?(path)
                    begin
                        upload = create_upload(user_id, path, filename)
                        if upload&.persisted?
                            image_url = html_for_upload(upload, filename)
                            img.replace(image_url)
                        end
                    rescue StandardError => e
                        puts "Error processing emoticon upload: #{e.message}"
                    end
                else
                    puts "File not found: #{path}"
                end
            else
                img.remove
            end
        end

        doc.css("iframe").each do |iframe|
            url = iframe["data-embed-src"] || iframe["src"]
            next unless url
    
            if match = url.match(%r{<___base_url___>/index\.php\?app=core&module=system&controller=embed&url=(.+)$})
                embedded_url = CGI.unescape(CGI.unescapeHTML(CGI.unescape(match[1])))
            elsif url.start_with?("https://www.youtube.com/embed/") or url.start_with?("https://www.youtube-nocookie.com/embed/")
                youtube_id = url.match(%r{/embed/([^?]+)})[1]
                embedded_url = "https://www.youtube.com/watch?v=#{youtube_id}"
            elsif url.match(%r{/topic/(\d+)-.*\?do=embed})
                topic_id = url.match(%r{/topic/(\d+)-.*\?do=embed})[1]
                discourse_topic_id = post_id_from_imported_post_id("t-#{topic_id}")
                if discourse_topic_id
                    embedded_url = "#{Discourse.base_url}/t/topic/#{discourse_topic_id}"
                end
            else
                iframe.replace(url)
            end
            if embedded_url
                parent = iframe.ancestors.to_a.find { |el| el.parent } || iframe
                formatted_url = "\n#{embedded_url.strip}\n"
                if parent && parent.parent
                    parent.content = formatted_url
                else
                    iframe.content = formatted_url
                end
            else 
                parent = iframe.ancestors.to_a.find { |el| el.parent }
                
                if parent && parent.parent
                    parent.remove
                else
                    iframe.remove
                end
            end
        end

        markdown = ReverseMarkdown.convert(doc.to_html)
        markdown
    end

    def mysql_query(sql)
        begin
        @client.query(sql)
        rescue Mysql2::Error => e
        puts "MySQL Query Error: #{e.message}"
        []
        end
    end
end

ImportScripts::IPBoard4.new.execute