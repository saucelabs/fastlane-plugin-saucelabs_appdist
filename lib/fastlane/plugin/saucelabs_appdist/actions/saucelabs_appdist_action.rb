module Fastlane
  module Actions
    module SharedValues
      SAUCELABS_APPDIST_UPLOAD_RESPONSE = :SAUCELABS_APPDIST_UPLOAD_RESPONSE
      SAUCELABS_APPDIST_UPLOAD_ERROR = :SAUCELABS_APPDIST_UPLOAD_ERROR
    end

    class SaucelabsAppdistAction < Action
      # Config that stays on this side of the wire.
      LOCAL_ONLY_PARAMS = %i[upload_url timeout api_version].freeze

      # Params whose lane name is also the upload field name.
      PASSTHROUGH_PARAMS = %i[
        api_key ipa apk symbols_file notify custom platform
        landing_page_mode app_description
      ].freeze

      # Params resolved as a pair or expanded into several fields.
      RECONCILED_PARAMS = %i[
        community_token landing_page_slug upload_to_saucelabs sync_to_saucelabs metadata
        release_notes folder build_groups
      ].freeze

      # 2.x name => 3.0 name
      RENAMED_PARAMS = {
        comment: :release_notes,
        folder_name: :folder,
        testers_groups: :build_groups,
        community_token: :landing_page_slug
      }.freeze

      METRICS_IGNORED = 'Session metrics came from the TestFairy SDK, which Mobile App Distribution does not ship.'.freeze
      OPTIONS_IGNORED = 'Session options came from the TestFairy SDK, which Mobile App Distribution does not ship.'.freeze

      # v3 reads none of these
      IGNORED_BY_V3 = {
        metrics: METRICS_IGNORED,
        options: OPTIONS_IGNORED,
        custom: 'No equivalent.'
      }.freeze

      # every option the v3 upload maps
      V3_PARAMS = (%i[
        api_key ipa apk symbols_file team_id notify tags metadata landing_page_mode
        app_description auto_update sync_to_saucelabs upload_to_saucelabs landing_page_slug platform
      ] + RENAMED_PARAMS.keys + RENAMED_PARAMS.values + LOCAL_ONLY_PARAMS + IGNORED_BY_V3.keys).uniq.freeze

      V3_UPLOAD_PATH = '/api/v3/builds/upload'.freeze
      V3_API_KEY_HEADER = 'X-API-Key'.freeze
      API_KEY_HINT = 'Use your own App Distribution API key: a key migrated from TestFairy works only with `api_version: :legacy`.'.freeze
      AUTO_UPDATE_VALUES = %w[on off true false 1 0].freeze

      # Mobile App Distribution ignores these. Legacy TestFairy servers still
      # read them, so they stay on the wire and only warn.
      IGNORED_BY_APPDIST = {
        app_description: 'Set the landing page description from the dashboard.',
        metrics: METRICS_IGNORED,
        options: OPTIONS_IGNORED,
        custom: 'No equivalent.',
        auto_update: 'No equivalent.'
      }.freeze

      BINARY_EXTENSIONS = %w(.ipa .apk .aab).freeze

      def self.upload_build(upload_url, ipa, options, timeout)
        post_upload(upload_url, '/api/upload/', ipa, options, timeout)
      end

      def self.upload_v3(upload_url, path, api_key, options, timeout)
        post_upload(upload_url, V3_UPLOAD_PATH, path, options, timeout) { |req| req.headers[V3_API_KEY_HEADER] = api_key.to_s.strip }
      rescue Faraday::ParsingError => e
        UI.user_error!("Sauce Labs App Distribution answered HTTP #{e.response_status || '?'} with a body that is not valid JSON. #{upload_url_hint}")
      end

      def self.post_upload(upload_url, endpoint, path, options, timeout)
        require 'faraday'
        require 'faraday/follow_redirects'
        require 'faraday/multipart'
        require 'faraday/retry'

        UI.success("Uploading to #{upload_url}...")

        connection = Faraday.new(url: upload_url) do |builder|
          builder.request(:multipart)
          builder.request(:url_encoded)
          builder.request(:retry, max: 3, interval: 5)
          builder.response(:json, content_type: /\bjson$/)
          builder.response(:follow_redirects, callback: method(:drop_api_key_on_other_host))
          builder.adapter(:net_http)
        end

        options[:file] = Faraday::Multipart::FilePart.new(path, 'application/octet-stream') if path && File.exist?(path)

        symbols_file = options.delete(:symbols_file)
        if symbols_file
          options[:symbols_file] = Faraday::Multipart::FilePart.new(symbols_file, 'application/octet-stream')
        end

        begin
          connection.post do |req|
            req.options.timeout = timeout
            req.url(endpoint)
            yield(req) if block_given?
            req.body = options
          end
        rescue Faraday::TimeoutError
          UI.crash!("Uploading build to Sauce Labs App Distribution timed out ⏳")
        end
      end
      private_class_method :post_upload

      # keep the key on the host it was meant for
      def self.drop_api_key_on_other_host(old_env, new_env)
        from = old_env[:url]
        to = new_env[:url]
        return if [from.scheme, from.host, from.port] == [to.scheme, to.host, to.port]

        new_env[:request_headers].delete(V3_API_KEY_HEADER)
      end
      private_class_method :drop_api_key_on_other_host

      def self.run(params)
        UI.success('Starting with ipa upload to Sauce Labs App Distribution...')
        Actions.lane_context.delete(SharedValues::SAUCELABS_APPDIST_UPLOAD_RESPONSE)
        Actions.lane_context.delete(SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR)

        path = params[:ipa] || params[:apk]
        UI.user_error!("No ipa or apk were given") unless path

        # One snapshot, taken before `params.values` back-fills defaults into
        # the same hash it reads from.
        given = provided_keys(params)
        v3 = v3?(params)
        if v3
          upload_options = v3_options(params, given)
        else
          warn_ignored_params(params, given)
          upload_options = client_options(params, given)
        end

        return path if Helper.test?

        response = if v3
                     upload_v3(params[:upload_url], path, params[:api_key], upload_options, params[:timeout])
                   else
                     upload_build(params[:upload_url], path, upload_options, params[:timeout])
                   end
        UI.user_error!(upload_error_message(response, api_v3: v3)) unless parse_response(response, api_v3: v3)

        result = Actions.lane_context[SharedValues::SAUCELABS_APPDIST_UPLOAD_RESPONSE]
        UI.success("Build successfully uploaded to Sauce Labs App Distribution.")
        UI.success("Response:\n#{JSON.pretty_generate(result)}")
        result
      end

      def self.v3?(params)
        params[:api_version].to_s.to_sym == :v3
      end

      # v3 upload fields, under their v3 names
      def self.v3_options(params, given = provided_keys(params))
        unknown = params.all_keys - V3_PARAMS
        UI.user_error!("Unknown parameter: #{unknown.first}") unless unknown.empty?

        warn_ignored_by_v3(params, given)
        warn_renamed_params(params, given)

        team_id = params[:team_id].to_s
        if team_id.empty?
          UI.user_error!('`team_id` is required by Sauce Labs App Distribution API v3: pass the id of the team that owns the app (`team_id: 42`). ' \
                         'Use `api_version: :legacy` only for a legacy TestFairy server.')
        end

        options = { team_id: team_id }

        notes = renamed_value(params, :comment, :release_notes, given).to_s
        options[:release_notes] = notes.gsub('\n', "\n") unless notes.empty?

        folder = normalized_folder(renamed_value(params, :folder_name, :folder, given) { |value| normalized_folder(value) })
        options[:folder] = folder if folder

        tags = Array(params[:tags]).map(&:to_s).map(&:strip).reject(&:empty?)
        options[:tags] = tags.join(',') unless tags.empty?

        groups = Array(renamed_value(params, :testers_groups, :build_groups, given)).map(&:to_s).map(&:strip).reject(&:empty?)
        UI.user_error!('`none` removes the groups granted this build, so it must be the only entry in `build_groups`.') if groups.include?('none') && groups.size > 1
        options[:allow_all_testers_to_build] = 'on' if groups.include?('all')
        groups -= ['all']
        options[:build_groups] = groups.join(',') unless groups.empty?

        options[:notify] = 'on' if %w[on 1].include?(params[:notify].to_s)
        options[:sync_to_saucelabs] = 'on' if sync_to_saucelabs(params, given) == 'on'

        slug = landing_page_slug(params, given)
        options[:landing_page_slug] = slug unless slug.empty?
        options[:landing_page_mode] = params[:landing_page_mode] if provided?(params, :landing_page_mode, given)
        options[:app_description] = params[:app_description] unless params[:app_description].to_s.strip.empty?
        if provided?(params, :auto_update, given)
          UI.user_error!("The auto_update value can only be on or off, not `#{params[:auto_update]}`") unless AUTO_UPDATE_VALUES.include?(params[:auto_update].to_s.downcase)
          options[:auto_update] = params[:auto_update]
        end
        options[:symbols_file] = params[:symbols_file] if params[:symbols_file]
        options[:platform] = params[:platform] if provided?(params, :platform, given) && !binary_upload?(params)

        options.merge(metadata_fields(params[:metadata]))
      end

      # The 2.x name or its 3.0 rename, whichever the lane set
      def self.renamed_value(params, old_key, new_key, given = provided_keys(params), &normalize)
        legacy = provided?(params, old_key, given) ? params[old_key] : nil
        current = provided?(params, new_key, given) ? params[new_key] : nil
        normalize ||= ->(value) { value }

        if legacy && current && normalize.call(legacy) != normalize.call(current)
          UI.user_error!("`#{old_key}: #{legacy.inspect}`#{env_source(params, old_key)} contradicts `#{new_key}: #{current.inspect}`#{env_source(params, new_key)}. Keep `#{new_key}`.")
        end

        current || legacy || params[old_key]
      end

      # " (from FL_…)" when the value came from the option's env var
      def self.env_source(params, key)
        return '' if params._values.key?(key)

        option = available_options.find { |o| o.key == key }
        option&.env_name ? " (from #{option.env_name})" : ''
      end

      def self.warn_renamed_params(params, given = provided_keys(params))
        RENAMED_PARAMS.each do |old_key, new_key|
          next unless provided?(params, old_key, given)

          UI.important("`#{old_key}` is deprecated — rename it to `#{new_key}`, the name Sauce Labs App Distribution API v3 uses.")
        end
      end

      def self.warn_ignored_by_v3(params, given = provided_keys(params))
        IGNORED_BY_V3.each do |key, reason|
          next unless provided?(params, key, given)

          UI.important("Sauce Labs App Distribution API v3 ignores `#{key}`, so it is not sent. #{reason}")
        end
        if provided?(params, :platform, given) && binary_upload?(params)
          UI.important('Sauce Labs App Distribution ignores `platform` for .ipa, .apk and .aab uploads: it reads the platform from the file. It applies to .zip uploads only.')
        end
        UI.important("`upload_url` uses http://, so the API key is sent unencrypted. Use https://.") if params[:upload_url].to_s.start_with?('http://')
      end

      # Same folder clean-up as the v1 upload, so both match the same app
      def self.normalized_folder(value)
        folder = value.to_s.split('/').map(&:strip).reject(&:empty?).join('/')
        folder.empty? ? nil : folder
      end

      # Build the upload fields. Every declared option is either mapped here or
      # named in LOCAL_ONLY_PARAMS — an option added without a mapping fails
      # loud instead of vanishing.
      def self.client_options(params, given = provided_keys(params))
        options = {}

        params.values.each_key do |key|
          value = params[key]

          case key
          when *LOCAL_ONLY_PARAMS, *RECONCILED_PARAMS
            next
          when *PASSTHROUGH_PARAMS
            options[key] = value
          when :team_id
            # 0.3.2 sent no team_id field at all, so don't start sending an
            # empty one: a server reading its presence as "filter by team"
            # would reject an upload that used to work.
            options[key] = value.to_s unless value.to_s.empty?
          when :comment
            options[key] = renamed_value(params, :comment, :release_notes, given)
          when :folder_name
            options[key] = renamed_value(params, :folder_name, :folder, given)
          when :testers_groups
            options[key] = Array(renamed_value(params, :testers_groups, :build_groups, given)).join(',')
          when :tags
            options[key] = Array(value).join(',')
          when :metrics
            options[key] = metrics_to_client(value).join(',')
          when :options
            options[key] = options_to_client(value).join(',')
          when :auto_update
            options['auto-update'] = value
          else
            UI.user_error!("Unknown parameter: #{key}")
          end
        end

        slug = landing_page_slug(params, given)
        options[:community_token] = slug
        options[:landing_page_slug] = slug

        sync = sync_to_saucelabs(params, given)
        options[:upload_to_saucelabs] = sync
        options[:sync_to_saucelabs] = sync

        options.merge(metadata_fields(params[:metadata]))
      end

      # `upload_to_saucelabs` is the legacy field name; Mobile App Distribution
      # reads `sync_to_saucelabs`. Both go out so one lane works on either.
      def self.sync_to_saucelabs(params, given = provided_keys(params))
        legacy = provided?(params, :upload_to_saucelabs, given) ? params[:upload_to_saucelabs] : nil
        current = provided?(params, :sync_to_saucelabs, given) ? params[:sync_to_saucelabs] : nil

        if legacy && current && legacy != current
          UI.user_error!("`upload_to_saucelabs: '#{legacy}'` contradicts `sync_to_saucelabs: '#{current}'`. Keep `sync_to_saucelabs`.")
        end

        UI.important("`upload_to_saucelabs` is deprecated — rename it to `sync_to_saucelabs`.") if legacy

        current || legacy || params[:sync_to_saucelabs]
      end

      # `community_token` is the legacy name for `landing_page_slug`.
      def self.landing_page_slug(params, given = provided_keys(params))
        legacy = provided?(params, :community_token, given) ? params[:community_token] : nil
        current = provided?(params, :landing_page_slug, given) ? params[:landing_page_slug] : nil

        if legacy && current && legacy != current
          UI.user_error!("`community_token: '#{legacy}'` contradicts `landing_page_slug: '#{current}'`. Pass one of them.")
        end

        current || legacy || ''
      end

      # Mobile App Distribution folds every `metadata_<key>` field into the
      # build's metadata, so one hash entry becomes one field.
      def self.metadata_fields(metadata)
        (metadata || {}).each_with_object({}) do |(key, value), fields|
          name = key.to_s.strip
          UI.user_error!("Metadata keys cannot be empty") if name.empty?

          fields["metadata_#{name}"] = value.to_s
        end
      end

      def self.warn_ignored_params(params, given = provided_keys(params))
        IGNORED_BY_APPDIST.each do |key, alternative|
          next unless provided?(params, key, given)

          UI.important("Sauce Labs Mobile App Distribution ignores `#{key}`. #{alternative} Legacy TestFairy servers still honor it.")
        end

        return unless provided?(params, :platform, given) && binary_upload?(params)

        UI.important('Sauce Labs Mobile App Distribution ignores `platform` for .ipa, .apk and .aab uploads — it reads the platform from the binary. The param applies to generic uploads only.')
      end

      # Keys the caller supplied, by lane argument or by env var.
      #
      # Two channels, read separately on purpose. `_values` holds ONLY
      # lane-passed values and must be read before `params.values` back-fills
      # defaults into that same hash. Env values never enter `_values` at all —
      # fastlane consults them later, inside `fetch` — so asking only `_values`
      # makes every FL_SAUCELABS_APPDIST_* value read as absent.
      def self.provided_keys(params)
        available_options.select do |option|
          params._values.key?(option.key) || !option.fetch_env_value.nil?
        end.map(&:key)
      end

      # True when the lane passed the param and gave it a real value.
      def self.provided?(params, key, given = provided_keys(params))
        given.include?(key) && ![nil, '', [], {}].include?(params[key])
      end

      def self.binary_upload?(params)
        path = params[:ipa] || params[:apk]
        return false unless path

        BINARY_EXTENSIONS.include?(File.extname(path.to_s).downcase)
      end

      def self.metrics_to_client(metrics)
        Array(metrics).map do |metric|
          case metric.to_sym
          when :cpu, :memory, :network, :gps, :battery, :mic, :wifi
            metric.to_s
          when :phone_signal
            'phone-signal'
          else
            UI.user_error!("Unknown metric: #{metric}")
          end
        end
      end

      def self.options_to_client(options)
        Array(options).map do |option|
          case option.to_sym
          when :shake, :anonymous
            option.to_s
          when :video_only_wifi
            'video-only-wifi'
          else
            UI.user_error!("Unknown option: #{option}")
          end
        end
      end

      # Surface the API's own code and message so a lane can act on them, and
      # keep the whole envelope in lane_context for retry logic.
      def self.upload_error_message(response, api_v3: false)
        body = response.body
        Actions.lane_context[SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR] = body

        if body.is_a?(Hash)
          # v1 {code, message}; v3 {error, error_code}, {error, message} or {error}
          code = body['code'] || body['error_code'] || (body['message'] && body['error'])
          message = body['message'] || body['error']
          Actions.lane_context[SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR] = { 'status' => 'fail', 'code' => code, 'message' => message }.merge(body) if api_v3
          hint = api_v3 && response.status == 401 ? " #{API_KEY_HINT}" : ''
          return "Sauce Labs App Distribution upload failed with code #{code}: #{message || '(no message)'}#{hint}" if code
          return "Sauce Labs App Distribution upload failed with HTTP #{response.status}: #{message}#{hint}" if message
        end

        return "Sauce Labs App Distribution upload failed with HTTP #{response.status}: #{body.inspect}" unless api_v3

        message = "Sauce Labs App Distribution upload failed with HTTP #{response.status}: #{body.to_s.strip[0, 200].inspect}"
        response.status == 404 ? "#{message}. #{upload_url_hint}" : message
      end

      def self.upload_url_hint
        "This server has no #{V3_UPLOAD_PATH}: check that `upload_url` is your App Distribution host, or set `api_version: :legacy` for a server still running legacy TestFairy."
      end

      def self.parse_response(response, api_v3: false)
        return false unless response.body.is_a?(Hash) && response.body['status'] == 'ok'

        Actions.lane_context[SharedValues::SAUCELABS_APPDIST_UPLOAD_RESPONSE] = api_v3 ? with_legacy_keys(response.body) : response.body
        invalid = api_v3 ? Array(response.body['invalid_build_groups']) : []
        UI.important("No tester group matches #{invalid.map { |name| "`#{name}`" }.join(', ')} in `build_groups`, so nobody got this build through it.") unless invalid.empty?
        # A retry that succeeds must not leave the earlier failure's envelope
        # behind for a later reader to mistake for this upload's result.
        Actions.lane_context.delete(SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR)

        true
      end
      private_class_method :parse_response

      V3_PLATFORM_LABELS = { 'ios' => 'iOS', 'android' => 'Android', 'other' => 'File' }.freeze

      # 2.x response key => where the API v3 response keeps it
      LEGACY_RESPONSE_KEYS = {
        'build_id' => 'build.id', 'project_id' => 'build.project_id', 'team_id' => 'build.team_id',
        'app_name' => 'build.appName', 'app_version' => 'build.version', 'file_size' => 'build.file_size',
        'platform' => 'build.platform', 'tags' => 'build.tags', 'metadata' => 'build.metadata',
        'landing_page_mode' => 'build.landing_page_mode', 'app_description' => 'build.app_description',
        'community_token' => 'build.landing_page_slug', 'landing_page_url' => 'build.landing_page_url',
        'download_page_url' => 'build.landing_page_url', 'build_specific_landing_page_url' => 'build.install_url',
        'symbols_download_url' => 'build.has_symbols',
        'build_url' => nil, 'invite_testers_url' => nil, 'app_url' => nil, 'icon_url' => nil,
        'options' => nil, 'has_testfairy_sdk' => nil, 'attachments' => nil
      }.freeze

      # response hash that warns once per deprecated 2.x key a lane reads
      class LegacyResponse < Hash
        def self.wrap(hash)
          new.merge!(hash)
        end

        def [](key)
          warn_deprecated(key)
          super
        end

        def fetch(key, *args, &block)
          warn_deprecated(key)
          super
        end

        def dig(key, *rest)
          warn_deprecated(key)
          super
        end

        private

        def warn_deprecated(key)
          name = key.to_s
          return unless LEGACY_RESPONSE_KEYS.key?(name)

          @warned ||= {}
          return if @warned[name]

          @warned[name] = true
          replacement = LEGACY_RESPONSE_KEYS[name]
          if replacement
            UI.important("Response key `#{name}` is deprecated — read `#{replacement}` instead.")
          else
            UI.important("Response key `#{name}` is deprecated and has no API v3 equivalent.")
          end
        end
      end

      # The v3 response plus the 2.x top-level keys rebuilt from it
      def self.with_legacy_keys(body)
        build = body['build']
        return body unless build.is_a?(Hash)

        install_url = build['install_url'].to_s
        host = install_url[%r{\Ahttps?://[^/]+}]
        project_url = host && build['project_id'] ? "#{host}/projects/#{build['project_id']}" : nil
        # slug install URLs carry no build token
        token_url = install_url.match?(%r{/install/[0-9a-f]{32}\z}) ? install_url : nil
        landing_url = build['landing_page_url'].to_s

        LegacyResponse.wrap(
          'build_id' => build['id']&.to_s,
          'project_id' => build['project_id']&.to_s,
          'team_id' => build['team_id']&.to_s,
          'app_name' => build['appName'] || build['package_name'],
          'app_version' => build['version'],
          'file_size' => build['file_size'],
          'build_url' => project_url,
          'download_page_url' => landing_url,
          'app_url' => token_url && "#{token_url}/download",
          'invite_testers_url' => project_url,
          'icon_url' => token_url && "#{token_url}/icon",
          'platform' => V3_PLATFORM_LABELS.fetch(build['platform'].to_s, 'Android'),
          'tags' => build['tags'] || [],
          'metadata' => build['metadata'] || {},
          'landing_page_url' => landing_url,
          'build_specific_landing_page_url' => install_url,
          'landing_page_mode' => build['landing_page_mode'],
          'community_token' => build['landing_page_slug'].to_s,
          'app_description' => build['app_description'].to_s,
          'symbols_download_url' => host && build['has_symbols'] ? "#{host}/api/v3/builds/#{build['id']}/symbols/download" : nil,
          'options' => '',
          'has_testfairy_sdk' => false,
          'attachments' => nil
        ).merge!(body)
      end

      def self.description
        'Upload a new build to Sauce Labs App Distribution'
      end

      def self.details
        'A Sauce Labs fastlane plugin for uploading iOS and Android builds to Mobile App Distribution (MAD).'
      end

      def self.available_options
        [
          # required
          FastlaneCore::ConfigItem.new(key: :api_key,
                                       env_name: "FL_SAUCELABS_APPDIST_API_KEY",
                                       description: "API Key for Sauce Labs App Distribution",
                                       sensitive: true,
                                       verify_block: proc do |value|
                                         UI.user_error!("No API key for Sauce Labs App Distribution given, pass using `api_key: 'key'`") unless value.to_s.length > 0
                                       end),
          FastlaneCore::ConfigItem.new(key: :ipa,
                                       env_name: 'SAUCELABS_APPDIST_IPA_PATH',
                                       description: 'Path to your IPA file for iOS',
                                       default_value: Actions.lane_context[SharedValues::IPA_OUTPUT_PATH],
                                       default_value_dynamic: true,
                                       optional: true,
                                       conflicting_options: [:apk],
                                       verify_block: proc do |value|
                                         UI.user_error!("Couldn't find ipa file at path '#{value}'") unless File.exist?(value)
                                       end),
          FastlaneCore::ConfigItem.new(key: :apk,
                                       env_name: 'SAUCELABS_APPDIST_APK_PATH',
                                       description: 'Path to your APK file for Android',
                                       default_value: Actions.lane_context[SharedValues::GRADLE_APK_OUTPUT_PATH],
                                       default_value_dynamic: true,
                                       optional: true,
                                       conflicting_options: [:ipa],
                                       verify_block: proc do |value|
                                         UI.user_error!("Couldn't find apk file at path '#{value}'") unless File.exist?(value)
                                       end),
          # optional
          FastlaneCore::ConfigItem.new(key: :symbols_file,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_SYMBOLS_FILE",
                                       description: "Symbols mapping file",
                                       default_value: Actions.lane_context[SharedValues::DSYM_OUTPUT_PATH],
                                       default_value_dynamic: true,
                                       verify_block: proc do |value|
                                         UI.user_error!("Couldn't find dSYM file at path '#{value}'") unless File.exist?(value)
                                       end),
          FastlaneCore::ConfigItem.new(key: :upload_url,
                                       env_name: "FL_SAUCELABS_APPDIST_UPLOAD_URL",
                                       description: "API URL for Sauce Labs App Distribution",
                                       default_value: "https://app.testfairy.com",
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :api_version,
                                       optional: true,
                                       type: Symbol,
                                       env_name: "FL_SAUCELABS_APPDIST_API_VERSION",
                                       description: "Upload API: :v3 (/api/v3/builds/upload) or :legacy (/api/upload, for legacy TestFairy servers)",
                                       default_value: :v3,
                                       verify_block: proc do |value|
                                         UI.user_error!("Unknown api_version `#{value}`. Use :v3 or :legacy") unless %i[v3 legacy].include?(value.to_s.to_sym)
                                       end),
          FastlaneCore::ConfigItem.new(key: :team_id,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_TEAM_ID",
                                       skip_type_validation: true,
                                       description: "Team that owns the app. Required with api_version :v3; with :legacy, needed when the same bundle id exists on more than one of your teams",
                                       default_value: '',
                                       verify_block: proc do |value|
                                         UI.user_error!("The team_id must be a number") unless value.to_s.empty? || value.to_s.match?(/\A\d+\z/)
                                       end),
          FastlaneCore::ConfigItem.new(key: :build_groups,
                                       optional: true,
                                       type: Array,
                                       env_name: 'FL_SAUCELABS_APPDIST_BUILD_GROUPS',
                                       description: 'Tester groups granted this build. `all` gives every tester of the organization access',
                                       default_value: []),
          FastlaneCore::ConfigItem.new(key: :testers_groups,
                                       optional: true,
                                       type: Array,
                                       short_option: '-g',
                                       env_name: "FL_SAUCELABS_APPDIST_TESTERS_GROUPS",
                                       description: "Deprecated name for `build_groups`. With :legacy it applies only when notify is on",
                                       default_value: []),
          FastlaneCore::ConfigItem.new(key: :metrics,
                                       optional: true,
                                       type: Array,
                                       env_name: "FL_SAUCELABS_APPDIST_METRICS",
                                       description: "Array of metrics to record (cpu,memory,network,phone_signal,gps,battery,mic,wifi). Legacy TestFairy SDK only",
                                       default_value: []),
          FastlaneCore::ConfigItem.new(key: :release_notes,
                                       optional: true,
                                       env_name: 'FL_SAUCELABS_APPDIST_RELEASE_NOTES',
                                       description: "Release notes for this upload, added to email notifications. Without it (and without `comment`) 'No comment provided' is sent",
                                       default_value: ''),
          FastlaneCore::ConfigItem.new(key: :comment,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_COMMENT",
                                       description: "Deprecated name for `release_notes`",
                                       default_value: 'No comment provided'),
          FastlaneCore::ConfigItem.new(key: :auto_update,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_AUTO_UPDATE",
                                       description: "App's Auto-update SDK setting, 'on' or 'off'. Sent with :v3 only when set; account owners and org admins only",
                                       default_value: 'off'),
          FastlaneCore::ConfigItem.new(key: :notify,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_NOTIFY",
                                       description: "Email the build's testers. Can be 'on', 'off', '1' or '0'",
                                       default_value: 'off',
                                       verify_block: proc do |value|
                                         UI.user_error!("The notify flag can only be on, off, 1 or 0 — any other value silently notifies nobody") unless %w(on off 1 0).include?(value.to_s)
                                       end),
          FastlaneCore::ConfigItem.new(key: :options,
                                       optional: true,
                                       type: Array,
                                       env_name: "FL_SAUCELABS_APPDIST_OPTIONS",
                                       description: "Array of options (shake,video_only_wifi,anonymous). Legacy TestFairy SDK only",
                                       default_value: []),
          FastlaneCore::ConfigItem.new(key: :custom,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_CUSTOM",
                                       description: "Array of custom options. Legacy TestFairy only — contact support for more information",
                                       default_value: ''),
          FastlaneCore::ConfigItem.new(key: :timeout,
                                       env_name: "FL_SAUCELABS_APPDIST_TIMEOUT",
                                       description: "Request timeout in seconds",
                                       type: Integer,
                                       optional: true),
          FastlaneCore::ConfigItem.new(key: :tags,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_TAGS",
                                       description: "Custom tags that can be used to organize your builds",
                                       type: Array,
                                       default_value: []),
          FastlaneCore::ConfigItem.new(key: :metadata,
                                       optional: true,
                                       type: Hash,
                                       env_name: "FL_SAUCELABS_APPDIST_METADATA",
                                       description: "Arbitrary key-value pairs to store on the build. Each pair is sent as a metadata_<key> field and comes back under `metadata` in the response",
                                       default_value: {}),
          FastlaneCore::ConfigItem.new(key: :folder,
                                       optional: true,
                                       env_name: 'FL_SAUCELABS_APPDIST_FOLDER',
                                       description: 'Dashboard folder of the app. Part of how an upload finds its app: keep it the same on every upload',
                                       default_value: ''),
          FastlaneCore::ConfigItem.new(key: :folder_name,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_FOLDER_NAME",
                                       description: "Deprecated name for `folder`",
                                       default_value: ''),
          FastlaneCore::ConfigItem.new(key: :landing_page_mode,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_LANDING_PAGE_MODE",
                                       description: "Visibility of the landing page, 'open' or 'closed'. With :v3 it is sent only when set, so the page keeps its current mode",
                                       default_value: 'open',
                                       verify_block: proc do |value|
                                         UI.user_error!("The landing page mode can only be open or closed") unless %w(open closed).include?(value)
                                       end),
          FastlaneCore::ConfigItem.new(key: :sync_to_saucelabs,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_SYNC_TO_SAUCELABS",
                                       description: "Also upload the file to Sauce Labs app storage. It can be 'on' or 'off'",
                                       default_value: 'off',
                                       verify_block: proc do |value|
                                         UI.user_error!("The sync to Sauce Labs can only be on or off") unless %w(on off).include?(value)
                                       end),
          FastlaneCore::ConfigItem.new(key: :upload_to_saucelabs,
                                       optional: true,
                                       deprecated: "Renamed to `sync_to_saucelabs`, which is the field Mobile App Distribution reads",
                                       env_name: "FL_SAUCELABS_APPDIST_UPLOAD_TO_SAUCELABS",
                                       description: "Upload file directly to Sauce Labs. It can be 'on' or 'off'",
                                       default_value: 'off',
                                       verify_block: proc do |value|
                                         UI.user_error!("The upload to Sauce Labs can only be on or off") unless %w(on off).include?(value)
                                       end),
          FastlaneCore::ConfigItem.new(key: :platform,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_PLATFORM",
                                       description: "Platform of a generic upload. Ignored for .ipa, .apk and .aab, whose platform comes from the binary",
                                       default_value: ''),
          FastlaneCore::ConfigItem.new(key: :landing_page_slug,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_LANDING_PAGE_SLUG",
                                       description: "Custom URL token for the landing page, served at /install/<slug>. 6-63 chars: letters, digits, dot, hyphen or underscore",
                                       default_value: ''),
          FastlaneCore::ConfigItem.new(key: :community_token,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_COMMUNITY_TOKEN",
                                       description: "Deprecated name for `landing_page_slug`",
                                       default_value: ''),
          FastlaneCore::ConfigItem.new(key: :app_description,
                                       optional: true,
                                       env_name: "FL_SAUCELABS_APPDIST_APP_DESCRIPTION",
                                       description: "Description shown on the app's install page. Blank leaves the current one",
                                       default_value: '')
        ]
      end

      def self.example_code
        [
          'saucelabs_appdist(
            api_key: "...",
            ipa: "./ipa_file.ipa",
            team_id: 42,
            release_notes: "Build #{lane_context[SharedValues::BUILD_NUMBER]}",
          )',
          'saucelabs_appdist(
            api_key: "...",
            apk: "../build/app/outputs/apk/qa/release/app-qa-release.apk",
            team_id: 42,
            release_notes: "Build #{lane_context[SharedValues::BUILD_NUMBER]}",
           )',
          'saucelabs_appdist(
            api_key: "...",
            ipa: "./ipa_file.ipa",
            team_id: 42,
            landing_page_slug: "my-app-beta",
            build_groups: ["QA"],
            notify: "on",
            metadata: { branch: "main", ci_build: "1234" },
          )'
        ]
      end

      def self.category
        :beta
      end

      def self.output
        [
          ['SAUCELABS_APPDIST_UPLOAD_RESPONSE', 'Full response from the upload API; with :v3 also the 2.x top-level keys rebuilt from it'],
          ['SAUCELABS_APPDIST_UPLOAD_ERROR', 'Full error envelope from a failed upload, as the API sent it']
        ]
      end

      def self.return_value
        'The upload response, the same hash as SAUCELABS_APPDIST_UPLOAD_RESPONSE'
      end

      def self.authors
        ["Sauce Labs"]
      end

      def self.is_supported?(platform)
        [:ios, :android].include?(platform)
      end
    end
  end
end
