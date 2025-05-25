require 'nokogiri'
require 'reverse_markdown'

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


    # doc.css('div.ipsSpoiler').reverse_each do |spoiler_div|
      
    #     # b) Get the spoiler title (defaults to “Spoiler”)
    #     title_el   = spoiler_div.at_css('.ipsSpoiler_header span')
    #     title_text = title_el&.text&.strip || 'Spoiler'
      
    #     # c) Find the contents element
    #     content_el = spoiler_div.at_css('.ipsSpoiler_contents')
    #     if content_el.nil?
    #       # a) Extract the imported post ID (data-cid), then map to real Post ID
    #       imported_cid = spoiler_div['data-cid']
    #       post_id = imported_cid && post_id_from_imported_post_id(imported_cid)
    #       puts "⚠️  #{Time.now.iso8601} — Missing .ipsSpoiler_contents for spoiler “#{title_text}”. Skipping. Post ID: #{post_id || 'unknown'} (imported CID: #{imported_cid || 'none'})"
    #       next
    #     end
      
    #     # # d) Convert inner HTML to Markdown, normalize line endings
    #     # inner_md = ReverseMarkdown.convert(content_el.to_html)
    #     #                  .strip
    #     #                  .gsub(/\r\n?/, "\n")
      
    #     # e) Build the [details] block
    #     details_block = <<~BB.chomp
    #       [details=#{title_text}]
    #       #{inner_md.inner_html}
    #       [/details]
    #     BB
      
    #     # f) Replace the entire <div class="ipsSpoiler"> with our BBCode
    #     spoiler_div.replace(details_block)
    #   end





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
                a.replace("ok")

                attach_id = match_data[1].to_i
                result = 0
                # result = mysql_query("SELECT attach_file, attach_location FROM #{TABLE_PREFIX}core_attachments WHERE attach_id = #{attach_id}").first
    
                # if result
                #     original_path = File.join(UPLOADS_DIR, result["attach_location"])
                #     directory = File.dirname(original_path)
                #     filename = result["attach_file"].encode("UTF-8", invalid: :replace, undef: :replace, replace: "")

                #     extname = File.extname(result["attach_location"])
                #     basename = File.basename(result["attach_location"], extname)

                #     new_filename = filename if File.extname(filename).length > 1
                #     new_filename ||= "#{filename}#{extname}"
                #     new_path = File.join(directory, new_filename)

                #     if File.exist?(original_path) && !File.exist?(new_path)
                #         File.rename(original_path, new_path)
                #     end
    
                #     if File.exist?(new_path)
                #         begin
                #             upload = create_upload(user_id, new_path, new_filename)
                #             if upload&.persisted?
                #                 new_url = html_for_upload(upload, new_filename)
                #                 if img
                #                     img.replace(new_url)
                #                     img.remove_attribute("data-src")
                #                     a.remove
                #                 else
                #                     a.replace("![#{new_filename}](#{new_url})")
                #                 end
                #             end
                #         rescue StandardError => e
                #             puts "Error processing attachment link: #{e.message}"
                #         end
                #     end
                # end
            end
        elsif (match_data = a["href"]&.match(%r{/attachment\.php\?id=(\d+)}))
            attach_id = match_data[1].to_i
            a.replace("ok")

            # result = mysql_query("SELECT attach_file, attach_location FROM #{TABLE_PREFIX}core_attachments WHERE attach_id = #{attach_id}").first
            # if result
            #     original_path = File.join(UPLOADS_DIR, result["attach_location"])
            #     directory = File.dirname(original_path)
            #     filename = result["attach_file"].encode("UTF-8", invalid: :replace, undef: :replace, replace: "")

            #     extname = File.extname(result["attach_location"])
            #     basename = File.basename(result["attach_location"], extname)

            #     new_filename = filename if File.extname(filename).length > 1
            #     new_filename ||= "#{filename}#{extname}"
            #     new_path = File.join(directory, new_filename)

            #     if File.exist?(original_path) && !File.exist?(new_path)
            #         File.rename(original_path, new_path)
            #     end

            #     if File.exist?(new_path)
            #         begin
            #             upload = create_upload(user_id, new_path, new_filename)
            #             if upload&.persisted?
            #                 new_url = html_for_upload(upload, new_filename)
            #                 a.replace(new_url)
            #             end
            #             rescue StandardError => e
            #         end
            #     end
            # end
        elsif(a["href"].to_s.start_with?("<fileStore.core_Attachment>/"))
            a.replace("ok")

            # filename = File.basename(a["href"].to_s).encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
            # extracted_path = a["href"].to_s.sub("<fileStore.core_Attachment>/", "")
            # path = File.join(UPLOADS_DIR, extracted_path)
            # if File.exist?(path)
            #     begin
            #         upload = create_upload(user_id, path, filename)
            #         if upload&.persisted?
            #             new_url = html_for_upload(upload, filename)
            #             a.replace(new_url)
            #         end
            #     rescue StandardError => e
            #     end
            # end
        elsif(a["href"].to_s.start_with?("<"))
            a.remove
        end
    end

    doc.css("img").each do |img|
        img["src"] = img["data-src"]
        img.remove_attribute("data-src")
        if img["src"]&.match(%r{/uploads/imageproxy/([^/]+)$})
        #     filename = $1
        #     path = File.join(UPLOADS_DIR, "imageproxy", filename)

        #     if File.exist?(path)
        #         begin
        #             upload = create_upload(user_id, path, filename)
        #             if upload&.persisted?
        #                 image_url = html_for_upload(upload, filename)
        #                 img.replace(image_url)
        #             end
        #         rescue StandardError => e
        #         end
        #     end
        elsif img["src"].to_s.start_with?("<fileStore.core_Attachment>/")
            filename = File.basename(img["src"].to_s).encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
            extracted_path = img["src"].to_s.sub("<fileStore.core_Attachment>/", "")
            # path = File.join(UPLOADS_DIR, extracted_path)

            # if File.exist?(path)
            #     begin
            #         upload = create_upload(user_id, path, filename)
            #         if upload&.persisted?
            #             image_url = html_for_upload(upload, filename)
            #             img.replace(image_url)
            #         end
            #     rescue StandardError => e
            #         puts "Error processing emoticon upload: #{e.message}"
            #     end
            # else
            #     puts "File not found: #{path}"
            # end       
        elsif img["src"]&.match(%r{^uploads/emoticons/(.+)$})
            filename = $1.encode("UTF-8", invalid: :replace, undef: :replace, replace: "")
            # path = File.join(UPLOADS_DIR, "emoticons", filename)
    
            # if File.exist?(path)
            #     begin
            #         upload = create_upload(user_id, path, filename)
            #         if upload&.persisted?
            #             image_url = html_for_upload(upload, filename)
            #             img.replace(image_url)
            #         end
            #     rescue StandardError => e
            #         puts "Error processing emoticon upload: #{e.message}"
            #     end
            # else
            #     puts "File not found: #{path}"
            # end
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


# Read from input file
input_html = File.read('input.html')

# Process content
output_md = clean_up(input_html)

# Write to output file
File.write('output.md', output_md)