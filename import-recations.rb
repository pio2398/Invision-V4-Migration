# frozen_string_literal: true

require "json"
require File.expand_path(File.dirname(__FILE__) + "/base.rb")

# Path to the JSON file you created earlier
JSON_FILE = "post_reactions.json"

puts "Loading reactions from #{JSON_FILE}..."
reactions_map = JSON.parse(File.read(JSON_FILE))
RateLimiter.disable

total_posts = reactions_map.size
processed_posts = 0

puts "Adding reactions to posts..."
reactions_map.each do |post_id_str, reactions|
  processed_posts += 1
  post_id = post_id_str.to_i
  post = Post.find_by(id: post_id)

  unless post
    puts "[#{processed_posts}/#{total_posts}] Skipping post #{post_id}: post not found"
    next
  end

  reactions.each do |r|
    user_id = r["user_id"]
    emoji   = r["emoji"] == "heart" ? "like" : r["emoji"]  # normalize heart to like

    user = User.find_by(id: user_id)
    unless user
      puts "[#{processed_posts}/#{total_posts}] Skipping reaction for post #{post_id}: user #{user_id} not found"
      next
    end

    begin
      if emoji == "like"
        # Fail for some post due to 
        # [46161/46504] Error adding like to post 202679 by user 8056: PG::NotNullViolation: ERROR:  null value in column "post_action_type_id" of relation "post_actions" violates not-null constraint
        # DETAIL:  Failing row contains (96052, 202679, 8056, null, null, 2025-08-24 09:39:52.650905, 2025-08-24 09:39:52.658368, null, null, f, null, f, null, null, null, null, null).
        # /var/www/discourse/vendor/bundle/ruby/3.3.0/gems/rack-mini-profiler-4.0.1/lib/patches/db/pg/alias_method.rb:109:in `exec'
        # /var/www/discourse/vendor/bundle/ruby/3.3.0/gems/rack-mini-profiler-4.0.1/lib/patches/db/pg/alias_method.rb:109:in `async_exec'
        # /var/www/discourse/vendor/bundle/ruby/3.3.0/gems/activerecord-8.0.2.1/lib/active_record/connection_adapters/postgresql/database_statements.rb:160:in `perform_query'
        # /var/www/discourse/vendor/bundle/ruby/3.3.0/gems/activerecord-8.0.2.1/lib/active_record/connection_adapters/abstract/database_statements.rb:556:in `block (2 levels) in raw_execute'
        # /var/www/discourse/vendor/bundle/ruby/3.3.0/gems/activerecord-8.0.2.1/lib/active_record/connection_adapters/abstract_adapter.rb:1015:in `block in with_raw_connection'
        # Retrying (attempt 3)...

        # Check default like in PostAction table
        already_exists = PostAction.exists?(
          post_id: post.id,
          user_id: user.id,
          post_action_type_id: PostActionType.types[:like]
        )

        if already_exists
          puts "[#{processed_posts}/#{total_posts}] Reaction like for post #{post_id} by user #{user_id} already exists, skipping"
        else
          retries = 0
          begin
            PostActionCreator.create(
              user,
              post,
              PostActionType.types[:like]
            )
            puts "[#{processed_posts}/#{total_posts}] Added like to post #{post_id} by user #{user_id}"
          rescue => e
            retries += 1
            puts "[#{processed_posts}/#{total_posts}] Error adding like to post #{post_id} by user #{user_id}: #{e.message}"
            puts e.backtrace.take(5).join("\n")
            if retries < 3
              puts "Retrying (attempt #{retries + 1})..."
              sleep 1
              retry
            else
              puts "Failed 3 times, exiting script."
              exit(1)
            end
          end
        end
      else
        # Custom emoji reaction
        reaction_record = DiscourseReactions::Reaction.find_by(post_id: post.id, reaction_value: emoji)
        already_exists = reaction_record && reaction_record.reaction_users.exists?(user_id: user.id)

        if already_exists
          puts "[#{processed_posts}/#{total_posts}] Reaction #{emoji} for post #{post_id} by user #{user_id} already exists, skipping"
        else
          retries = 0
          begin
            DiscourseReactions::ReactionManager
              .new(reaction_value: emoji, user: user, post: post)
              .toggle!
            puts "[#{processed_posts}/#{total_posts}] Added reaction #{emoji} to post #{post_id} by user #{user_id}"
          rescue => e
            retries += 1
            puts "[#{processed_posts}/#{total_posts}] Error adding reaction #{emoji} to post #{post_id} by user #{user_id}: #{e.message}"
            puts e.backtrace.take(5).join("\n")
            if retries < 3
              puts "Retrying (attempt #{retries + 1})..."
              sleep 1
              retry
            else
              puts "Failed 3 times"
              # exit(1)
            end
          end
        end
      end
    rescue => e
      puts "[#{processed_posts}/#{total_posts}] Unexpected error for post #{post_id} user #{user_id}: #{e.message}"
    end
  end
end

RateLimiter.enable
puts "All reactions processed!"
