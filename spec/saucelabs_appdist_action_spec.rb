describe Fastlane::Actions::SaucelabsAppdistAction do
  let(:action) { Fastlane::Actions::SaucelabsAppdistAction }

  before do
    @tmp_ipa = File.join(Dir.tmpdir, 'test.ipa')
    File.write(@tmp_ipa, 'dummy ipa content')
  end

  after do
    File.delete(@tmp_ipa) if File.exist?(@tmp_ipa)
  end

  def config(values = {})
    FastlaneCore::Configuration.create(
      action.available_options,
      { api_key: 'abc123', ipa: @tmp_ipa }.merge(values)
    )
  end

  def fields(values = {})
    action.client_options(config(values))
  end

  describe '#run' do
    it 'returns the ipa path in test mode' do
      result = Fastlane::FastFile.new.parse("lane :test do
        saucelabs_appdist(api_key: 'abc123', ipa: '#{@tmp_ipa}', team_id: 42)
      end").runner.execute(:test)

      expect(result).to eq(@tmp_ipa)
    end

    it 'returns the apk path in test mode' do
      tmp_apk = File.join(Dir.tmpdir, 'test.apk')
      File.write(tmp_apk, 'dummy apk content')

      result = Fastlane::FastFile.new.parse("lane :test do
        saucelabs_appdist(api_key: 'abc123', apk: '#{tmp_apk}', team_id: 42)
      end").runner.execute(:test)

      expect(result).to eq(tmp_apk)

      File.delete(tmp_apk) if File.exist?(tmp_apk)
    end

    it 'raises an error if no ipa or apk is provided' do
      expect do
        Fastlane::FastFile.new.parse("lane :test do
          saucelabs_appdist(api_key: 'abc123')
        end").runner.execute(:test)
      end.to raise_error(FastlaneCore::Interface::FastlaneError, "No ipa or apk were given")
    end
  end

  describe '#client_options' do
    it 'sends a full 2.x lane exactly as plugin 2.1.1 did' do
      allow(FastlaneCore::UI).to receive(:important)
      lane = { api_version: :legacy, team_id: 42, comment: 'notes', folder_name: 'ios / pay', testers_groups: %w[QA Beta], tags: %w[a b],
               metadata: { branch: 'main' }, landing_page_slug: 'my-app-beta', landing_page_mode: 'closed', notify: 'on', sync_to_saucelabs: 'on',
               app_description: 'd', auto_update: 'on', metrics: %i[cpu phone_signal], options: [:video_only_wifi], custom: 'c', platform: 'ios' }

      expect(fields(lane).transform_keys(&:to_s)).to eq(
        'api_key' => 'abc123', 'apk' => nil, 'app_description' => 'd', 'auto-update' => 'on', 'comment' => 'notes', 'community_token' => 'my-app-beta',
        'custom' => 'c', 'folder_name' => 'ios / pay', 'ipa' => @tmp_ipa, 'landing_page_mode' => 'closed', 'landing_page_slug' => 'my-app-beta',
        'metadata_branch' => 'main', 'metrics' => 'cpu,phone-signal', 'notify' => 'on', 'options' => 'video-only-wifi', 'platform' => 'ios',
        'symbols_file' => nil, 'sync_to_saucelabs' => 'on', 'tags' => 'a,b', 'team_id' => '42', 'testers_groups' => 'QA,Beta', 'upload_to_saucelabs' => 'on'
      )
      expect(fields(lane).keys.map(&:to_s)).to eq(%w[api_key ipa team_id comment folder_name testers_groups tags landing_page_mode notify app_description
                                                     auto-update metrics options custom platform apk symbols_file community_token landing_page_slug
                                                     upload_to_saucelabs sync_to_saucelabs metadata_branch])
    end

    it 'maps every declared option' do
      expect { fields }.not_to raise_error
    end

    it 'refuses an option it has no mapping for, rather than dropping it' do
      unmapped = FastlaneCore::ConfigItem.new(key: :not_mapped_anywhere, optional: true, default_value: 'x')
      params = FastlaneCore::Configuration.create(
        action.available_options + [unmapped],
        { api_key: 'abc123', ipa: @tmp_ipa }
      )

      expect { action.client_options(params) }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /Unknown parameter: not_mapped_anywhere/)
    end

    it 'keeps local-only config off the wire' do
      expect(fields.keys).not_to include(:upload_url, :timeout, :api_version)
    end

    it 'sends team_id' do
      expect(fields(team_id: 42)[:team_id]).to eq('42')
    end

    it 'sends no team_id field at all when none was given' do
      expect(fields.keys).not_to include(:team_id)
    end

    it 'sends the legacy auto-update field name' do
      expect(fields(auto_update: 'on')['auto-update']).to eq('on')
    end

    it 'joins array params into comma-separated fields' do
      expect(fields(tags: %w(qa nightly))[:tags]).to eq('qa,nightly')
      expect(fields(testers_groups: %w(QA Developers))[:testers_groups]).to eq('QA,Developers')
    end
  end

  describe 'sync_to_saucelabs' do
    it 'sends both field names so one lane works on either server' do
      result = fields(sync_to_saucelabs: 'on')

      expect(result[:sync_to_saucelabs]).to eq('on')
      expect(result[:upload_to_saucelabs]).to eq('on')
    end

    it 'maps the deprecated name onto the field App Distribution reads' do
      expect(FastlaneCore::UI).to receive(:important).with(/`upload_to_saucelabs` is deprecated/)

      result = fields(upload_to_saucelabs: 'on')

      expect(result[:sync_to_saucelabs]).to eq('on')
      expect(result[:upload_to_saucelabs]).to eq('on')
    end

    it 'defaults to off without a deprecation warning' do
      expect(FastlaneCore::UI).not_to receive(:important)

      expect(fields[:sync_to_saucelabs]).to eq('off')
    end

    it 'refuses contradicting values' do
      expect { fields(sync_to_saucelabs: 'on', upload_to_saucelabs: 'off') }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /contradicts/)
    end

    it 'never lets the deprecated name quietly override an explicit off' do
      expect { fields(sync_to_saucelabs: 'off', upload_to_saucelabs: 'on') }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /contradicts/)
    end
  end

  describe 'landing_page_slug' do
    it 'sends both the new and the legacy field name' do
      result = fields(landing_page_slug: 'my-app-beta')

      expect(result[:landing_page_slug]).to eq('my-app-beta')
      expect(result[:community_token]).to eq('my-app-beta')
    end

    it 'accepts the legacy community_token as an alias' do
      result = fields(community_token: 'my-app-beta')

      expect(result[:landing_page_slug]).to eq('my-app-beta')
      expect(result[:community_token]).to eq('my-app-beta')
    end

    it 'sends an empty slug when neither is set, which the server reads as "leave it alone"' do
      expect(fields[:landing_page_slug]).to eq('')
    end

    it 'refuses contradicting values' do
      expect { fields(landing_page_slug: 'new-slug', community_token: 'old-slug') }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /contradicts/)
    end
  end

  describe 'metadata' do
    it 'expands each pair into a metadata_ field' do
      result = fields(metadata: { branch: 'main', ci_build: 1234 })

      expect(result['metadata_branch']).to eq('main')
      expect(result['metadata_ci_build']).to eq('1234')
    end

    it 'sends no metadata field when the hash is empty' do
      expect(fields.keys.grep(/^metadata_/)).to eq([])
    end

    it 'refuses a blank key' do
      expect { fields(metadata: { '  ' => 'x' }) }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /Metadata keys cannot be empty/)
    end
  end

  describe 'values supplied through env vars' do
    around do |example|
      @env_key = nil
      example.run
      ENV.delete(@env_key) if @env_key
    end

    def with_env(key, value)
      @env_key = key
      ENV[key] = value
      fields
    end

    it 'honours the legacy community_token env var' do
      result = with_env('FL_SAUCELABS_APPDIST_COMMUNITY_TOKEN', 'env-slug')

      expect(result[:community_token]).to eq('env-slug')
      expect(result[:landing_page_slug]).to eq('env-slug')
    end

    it 'honours the landing_page_slug env var' do
      result = with_env('FL_SAUCELABS_APPDIST_LANDING_PAGE_SLUG', 'env-slug')

      expect(result[:landing_page_slug]).to eq('env-slug')
      expect(result[:community_token]).to eq('env-slug')
    end

    it 'honours the deprecated upload_to_saucelabs env var' do
      allow(FastlaneCore::UI).to receive(:important)
      result = with_env('FL_SAUCELABS_APPDIST_UPLOAD_TO_SAUCELABS', 'on')

      expect(result[:sync_to_saucelabs]).to eq('on')
      expect(result[:upload_to_saucelabs]).to eq('on')
    end

    it 'honours the sync_to_saucelabs env var' do
      result = with_env('FL_SAUCELABS_APPDIST_SYNC_TO_SAUCELABS', 'on')

      expect(result[:sync_to_saucelabs]).to eq('on')
      expect(result[:upload_to_saucelabs]).to eq('on')
    end

    it 'warns about an ignored param supplied through its env var' do
      @env_key = 'FL_SAUCELABS_APPDIST_CUSTOM'
      ENV[@env_key] = 'legacy-only'

      expect(FastlaneCore::UI).to receive(:important).with(/ignores `custom`/)
      action.warn_ignored_params(config)
    end

    # Env values do go through the option's verify block — fastlane calls it
    # inside ConfigItem#fetch_env_value — but only when the value is read, not
    # at config creation. Either way the lane fails loud rather than notifying
    # nobody.
    it 'validates an env value, so a bad notify cannot slip through' do
      @env_key = 'FL_SAUCELABS_APPDIST_NOTIFY'
      ENV[@env_key] = 'true'

      expect { fields }.to raise_error(FastlaneCore::Interface::FastlaneError, /notify flag can only be/)
    end
  end

  describe '#warn_ignored_params' do
    it 'warns for each param App Distribution ignores' do
      action::IGNORED_BY_APPDIST.each_key do |key|
        value = case key
                when :metrics then [:cpu]
                when :options then [:shake]
                when :auto_update then 'on'
                else 'something'
                end

        expect(FastlaneCore::UI).to receive(:important).with(/ignores `#{key}`/)
        action.warn_ignored_params(config(key => value))
      end
    end

    it 'stays quiet about testers_groups, which App Distribution reads' do
      expect(FastlaneCore::UI).not_to receive(:important)

      action.warn_ignored_params(config(testers_groups: %w(QA)))
    end

    it 'stays quiet when every ignored param is left at its default' do
      expect(FastlaneCore::UI).not_to receive(:important)

      action.warn_ignored_params(config)
    end

    it 'warns that platform is ignored for a binary upload' do
      expect(FastlaneCore::UI).to receive(:important).with(/ignores `platform`/)

      action.warn_ignored_params(config(platform: 'windowsphone'))
    end

    it 'stays quiet about platform when no binary is uploaded' do
      tmp_zip = File.join(Dir.tmpdir, 'test.zip')
      File.write(tmp_zip, 'dummy zip content')

      expect(FastlaneCore::UI).not_to receive(:important)
      action.warn_ignored_params(config(ipa: tmp_zip, platform: 'windowsphone'))

      File.delete(tmp_zip) if File.exist?(tmp_zip)
    end
  end

  describe '#upload_error_message' do
    it 'surfaces the API code and message' do
      response = double(status: 400, body: { 'status' => 'fail', 'code' => 136, 'message' => 'Invalid team_id.' })

      expect(action.upload_error_message(response))
        .to eq('Sauce Labs App Distribution upload failed with code 136: Invalid team_id.')
    end

    it 'keeps the whole envelope in lane_context for retry logic' do
      body = { 'status' => 'fail', 'code' => 125, 'message' => 'community_token is already in use.' }
      action.upload_error_message(double(status: 400, body: body))

      expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]).to eq(body)
    end

    it 'clears a previous failure envelope once an upload succeeds' do
      action.upload_error_message(double(status: 400, body: { 'status' => 'fail', 'code' => 136, 'message' => 'x' }))
      action.send(:parse_response, double(status: 200, body: { 'status' => 'ok', 'build_id' => '1' }))

      expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]).to be_nil
    end

    it 'falls back to the HTTP status when the body carries no code' do
      expect(action.upload_error_message(double(status: 502, body: '<html>bad gateway</html>')))
        .to match(/HTTP 502/)
    end
  end

  describe '#upload_build' do
    it 'wires the multipart, retry and follow-redirects middleware and sends both files as FilePart' do
      tmp_dsym = File.join(Dir.tmpdir, 'test.dSYM.zip')
      File.write(tmp_dsym, 'dummy symbols')
      posted = nil
      middleware = nil

      allow(Faraday).to receive(:new).and_wrap_original do |original, *args, &block|
        connection = original.call(*args, &block)
        middleware = connection.builder.handlers.map(&:klass)
        allow(connection).to receive(:post) do |&request|
          posted = connection.build_request(:post, &request)
          double(status: 200, body: { 'status' => 'ok' })
        end
        connection
      end

      action.upload_build('https://app.testfairy.com', @tmp_ipa, { api_key: 'abc123', symbols_file: tmp_dsym }, 30)

      expect(middleware).to include(Faraday::Multipart::Middleware, Faraday::Retry::Middleware, Faraday::FollowRedirects::Middleware)
      expect(posted.path).to eq('/api/upload/')
      expect(posted.options.timeout).to eq(30)
      expect(posted.body[:file]).to be_a(Faraday::Multipart::FilePart)
      expect(posted.body[:symbols_file]).to be_a(Faraday::Multipart::FilePart)
      expect(posted.body[:api_key]).to eq('abc123')
    ensure
      File.delete(tmp_dsym) if File.exist?(tmp_dsym)
    end

    it 'treats an empty or non-JSON body as a failure instead of raising' do
      expect(action.send(:parse_response, double(status: 401, body: ''))).to be(false)
      expect(action.send(:parse_response, double(status: 401, body: nil))).to be(false)
    end
  end

  describe '#available_options' do
    it 'has the correct default upload_url' do
      upload_url_option = action.available_options.find { |o| o.key == :upload_url }
      expect(upload_url_option.default_value).to eq('https://app.testfairy.com')
    end

    it 'rejects a notify value neither server acts on' do
      expect { config(notify: 'true') }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /notify flag can only be/)
    end

    it 'describes notify the same way the verify block validates it' do
      notify = action.available_options.find { |o| o.key == :notify }
      %w(on off 1 0).each { |value| expect(notify.description).to include("'#{value}'") }
    end

    it 'accepts the notify values both servers act on' do
      %w(on off 1 0).each { |value| expect { config(notify: value) }.not_to raise_error }
    end

    it 'rejects a non-numeric team_id' do
      expect { config(team_id: 'not-a-number') }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /team_id must be a number/)
    end

    it 'defaults api_version to :v3' do
      expect(action.available_options.find { |o| o.key == :api_version }.default_value).to eq(:v3)
    end

    it 'accepts :legacy and :v3' do
      %i[legacy v3].each { |value| expect { config(api_version: value) }.not_to raise_error }
    end

    it 'rejects an unknown api_version' do
      expect { config(api_version: :v9) }
        .to raise_error(FastlaneCore::Interface::FastlaneError, /Use :v3 or :legacy/)
    end
  end

  describe 'api_version :v3' do
    def v3_fields(values = {})
      action.v3_options(config({ team_id: 42 }.merge(values)))
    end

    let(:legacy_field_names) { %i[comment folder_name testers_groups community_token upload_to_saucelabs api_key] + ['auto-update'] }

    describe '#run' do
      it 'refuses to upload without team_id' do
        expect do
          Fastlane::FastFile.new.parse("lane :test do
            saucelabs_appdist(api_key: 'abc123', ipa: '#{@tmp_ipa}')
          end").runner.execute(:test)
        end.to raise_error(FastlaneCore::Interface::FastlaneError, /`team_id` is required/)
      end

      it 'still uploads without team_id on :legacy' do
        result = Fastlane::FastFile.new.parse("lane :test do
          saucelabs_appdist(api_key: 'abc123', ipa: '#{@tmp_ipa}', api_version: :legacy)
        end").runner.execute(:test)

        expect(result).to eq(@tmp_ipa)
      end

      it 'uploads through v3 with the key in the header, never through /api/upload' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        expect(action).not_to receive(:upload_build)
        expect(action).to receive(:upload_v3).with('https://app.testfairy.com', @tmp_ipa, 'abc123', hash_including(team_id: '42'), nil)
                                             .and_return(double(status: 201, body: { 'status' => 'ok', 'build' => { 'id' => 7 } }))

        action.run(config(team_id: 42))
      end

      it 'uploads :legacy through /api/upload with the key in the body, and warns about the params MAD ignores' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        expect(action).not_to receive(:upload_v3)
        expect(FastlaneCore::UI).to receive(:important).with(/ignores `metrics`/)
        expect(action).to receive(:upload_build).with('https://app.testfairy.com', @tmp_ipa, hash_including(api_key: 'abc123'), nil)
                                                .and_return(double(status: 200, body: { 'status' => 'ok', 'build_id' => '7' }))

        expect(action.run(config(api_version: :legacy, metrics: [:cpu]))).to eq('status' => 'ok', 'build_id' => '7')
      end

      it 'keeps the 2.x error keys next to the v3 ones in lane_context' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        allow(action).to receive(:upload_v3).and_return(double(status: 400, body: { 'error' => 'Unknown team_id.', 'error_code' => 'unknown_team' }))

        expect { action.run(config(team_id: 42)) }.to raise_error(FastlaneCore::Interface::FastlaneError)
        expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR])
          .to eq('status' => 'fail', 'code' => 'unknown_team', 'message' => 'Unknown team_id.', 'error' => 'Unknown team_id.', 'error_code' => 'unknown_team')
      end

      it 'warns about build_groups names that matched no group' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        allow(action).to receive(:upload_v3).and_return(double(status: 201, body: { 'status' => 'ok', 'build' => { 'id' => 7 }, 'invalid_build_groups' => ['QA Typo'] }))

        expect(FastlaneCore::UI).to receive(:important).with(/No tester group matches `QA Typo`/)
        action.run(config(team_id: 42, build_groups: ['QA Typo']))
      end

      it 'turns a body that is not JSON into an upload error' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        allow(action).to receive(:post_upload).and_raise(Faraday::ParsingError.new('unexpected token', { status: 502 }))

        expect { action.run(config(team_id: 42)) }.to raise_error(FastlaneCore::Interface::FastlaneError, /HTTP 502 with a body that is not valid JSON/)
      end

      it 'returns the response and keeps it in lane_context' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        allow(action).to receive(:upload_v3).and_return(double(status: 201, body: { 'status' => 'ok', 'build' => { 'id' => 7 } }))

        result = action.run(config(team_id: 42))

        expect(result['build_id']).to eq('7')
        expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_RESPONSE]).to eq(result)
      end

      it 'clears the previous upload\'s response and error before it starts' do
        Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR] = { 'error' => 'conflict' }
        Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_RESPONSE] = { 'status' => 'ok' }

        expect { action.run(config) }.to raise_error(FastlaneCore::Interface::FastlaneError, /`team_id` is required/)
        expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]).to be_nil
        expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_RESPONSE]).to be_nil
      end

      it 'reads team_id and api_version from their env vars' do
        ENV['FL_SAUCELABS_APPDIST_TEAM_ID'] = '7'
        ENV['FL_SAUCELABS_APPDIST_API_VERSION'] = 'legacy'
        expect(action.v3?(config)).to be(false)
        ENV['FL_SAUCELABS_APPDIST_API_VERSION'] = 'v3'
        expect(action.v3_options(config)[:team_id]).to eq('7')
      ensure
        ENV.delete('FL_SAUCELABS_APPDIST_TEAM_ID')
        ENV.delete('FL_SAUCELABS_APPDIST_API_VERSION')
      end

      {
        'an HTML 404 from a server without API v3' => [404, '<html><body>Not Found</body></html>', %r{HTTP 404: "<html><body>Not Found</body></html>"\. .*api_version: :legacy}],
        'an empty 500' => [500, '', /HTTP 500: ""\z/],
        'a 502 with no body' => [502, nil, /HTTP 502: ""\z/],
        'a 401 JSON' => [401, { 'error' => 'Invalid API key.' }, /HTTP 401: Invalid API key\. Use your own App Distribution API key/]
      }.each do |name, (status, body, message)|
        it "explains #{name}" do
          allow(Fastlane::Helper).to receive(:test?).and_return(false)
          allow(action).to receive(:upload_v3).and_return(double(status: status, body: body))

          expect { action.run(config(team_id: 42)) }.to raise_error(FastlaneCore::Interface::FastlaneError, message)
          expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]).to include(body.is_a?(Hash) ? body : {}) if body.is_a?(Hash)
          expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]).to eq(body) unless body.is_a?(Hash)
        end
      end

      it 'caps a long HTML error page' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        allow(action).to receive(:upload_v3).and_return(double(status: 503, body: "<html>#{'x' * 5000}</html>"))

        expect { action.run(config(team_id: 42)) }.to raise_error(FastlaneCore::Interface::FastlaneError) { |e| expect(e.message.length).to be < 320 }
      end

      it 'raises the v3 error code and message' do
        allow(Fastlane::Helper).to receive(:test?).and_return(false)
        body = { 'error' => 'conflict', 'message' => 'A build with this version and version code already exists.', 'existing_build_id' => 9 }
        allow(action).to receive(:upload_v3).and_return(double(status: 409, body: body))

        expect { action.run(config(team_id: 42)) }
          .to raise_error(FastlaneCore::Interface::FastlaneError, /code conflict: A build with this version/)
        expect(Fastlane::Actions.lane_context[Fastlane::Actions::SharedValues::SAUCELABS_APPDIST_UPLOAD_ERROR]).to include(body)
      end
    end

    describe '#v3_options' do
      it 'maps every declared option' do
        expect { v3_fields }.not_to raise_error
      end

      it 'puts every option on the wire, or names it as one that never is' do
        allow(FastlaneCore::UI).to receive(:important)
        off_the_wire = %i[api_key ipa apk upload_url timeout api_version] + action::IGNORED_BY_V3.keys
        samples = { team_id: 7, notify: 'on', landing_page_mode: 'closed', sync_to_saucelabs: 'on', upload_to_saucelabs: 'on', auto_update: 'on',
                    symbols_file: @tmp_ipa, metadata: { k: 'v' }, metrics: [:cpu], options: [:shake] }
        tmp_zip = File.join(Dir.tmpdir, 'drift.zip')
        File.write(tmp_zip, 'zip')

        (action.available_options.map(&:key) - off_the_wire).each do |key|
          option = action.available_options.find { |o| o.key == key }
          value = samples.fetch(key) { option.data_type == Array ? ['QA'] : 'set-by-spec' }
          values = key == :platform ? { platform: 'windows', ipa: tmp_zip } : { key => value }

          expect(v3_fields(values)).not_to eq(v3_fields(values.slice(:ipa))), "`#{key}` changed nothing on the v3 wire"
        end
      ensure
        FileUtils.rm_f(tmp_zip) if tmp_zip
      end

      it 'refuses an auto_update value the server would reject, before uploading' do
        expect { v3_fields(auto_update: 'yes') }.to raise_error(FastlaneCore::Interface::FastlaneError, /auto_update value can only be on or off/)
        %w[on off true false 1 0 ON].each { |value| expect(v3_fields(auto_update: value)[:auto_update]).to eq(value) }
      end

      it 'refuses `none` beside other build_groups, as the server does' do
        expect { v3_fields(build_groups: %w[none all]) }.to raise_error(FastlaneCore::Interface::FastlaneError, /`none` .* only entry/)
        expect(v3_fields(build_groups: %w[none])[:build_groups]).to eq('none')
      end

      it 'treats folder names that clean up to the same folder as one' do
        allow(FastlaneCore::UI).to receive(:important)

        expect(v3_fields(folder_name: 'ios', folder: ' ios/ ')[:folder]).to eq('ios')
      end

      it 'says when a contradicting value came from an env var' do
        allow(FastlaneCore::UI).to receive(:important)
        ENV['FL_SAUCELABS_APPDIST_COMMENT'] = 'from ci'

        expect { v3_fields(release_notes: 'from lane') }
          .to raise_error(FastlaneCore::Interface::FastlaneError, /`comment: "from ci"` \(from FL_SAUCELABS_APPDIST_COMMENT\) contradicts `release_notes: "from lane"`/)
      ensure
        ENV.delete('FL_SAUCELABS_APPDIST_COMMENT')
      end

      it 'refuses an option it has no mapping for' do
        unmapped = FastlaneCore::ConfigItem.new(key: :not_mapped_anywhere, optional: true, default_value: 'x')
        params = FastlaneCore::Configuration.create(action.available_options + [unmapped], { api_key: 'abc123', ipa: @tmp_ipa, team_id: 42 })

        expect { action.v3_options(params) }
          .to raise_error(FastlaneCore::Interface::FastlaneError, /Unknown parameter: not_mapped_anywhere/)
      end

      it 'sends a bare upload as team_id and the default release notes only' do
        expect(v3_fields).to eq(team_id: '42', release_notes: 'No comment provided')
      end

      it 'never sends a 2.x field name, local config or the api key' do
        allow(FastlaneCore::UI).to receive(:important)
        result = v3_fields(comment: 'x', folder_name: 'f', testers_groups: %w[QA], community_token: 'my-app-beta',
                           upload_to_saucelabs: 'on', auto_update: 'on', timeout: 5)

        expect(result.keys).not_to include(*legacy_field_names, :upload_url, :timeout, :api_version)
      end

      it 'requires team_id' do
        expect { action.v3_options(config) }.to raise_error(FastlaneCore::Interface::FastlaneError, /`team_id` is required/)
      end

      describe 'renamed params' do
        it 'sends release_notes, turning a literal \n into a line break' do
          expect(v3_fields(release_notes: 'one\ntwo')[:release_notes]).to eq("one\ntwo")
        end

        it 'warns about each 2.x name and still applies its value' do
          {
            comment: ['notes', :release_notes, 'notes'],
            folder_name: ['ios', :folder, 'ios'],
            testers_groups: [%w[QA], :build_groups, 'QA'],
            community_token: ['my-app-beta', :landing_page_slug, 'my-app-beta']
          }.each do |old_key, (value, new_key, sent)|
            expect(FastlaneCore::UI).to receive(:important).with(/`#{old_key}` is deprecated — rename it to `#{new_key}`/)
            expect(v3_fields(old_key => value)[new_key]).to eq(sent)
          end
        end

        it 'stays quiet when the 3.0 names are used' do
          expect(FastlaneCore::UI).not_to receive(:important)

          v3_fields(release_notes: 'n', folder: 'ios', build_groups: %w[QA], landing_page_slug: 'my-app-beta', sync_to_saucelabs: 'on')
        end

        it 'refuses an old and a new name that disagree' do
          allow(FastlaneCore::UI).to receive(:important)

          expect { v3_fields(comment: 'old', release_notes: 'new') }
            .to raise_error(FastlaneCore::Interface::FastlaneError, /contradicts `release_notes/)
        end
      end

      it 'cleans the folder up like the v1 upload does' do
        expect(v3_fields(folder: ' / ios /  payments / ')[:folder]).to eq('ios/payments')
        expect(v3_fields(folder: ' / ').keys).not_to include(:folder)
      end

      describe 'build_groups' do
        it 'grants the groups whether or not notify is on' do
          expect(v3_fields(build_groups: %w[QA Beta])).to include(build_groups: 'QA,Beta')
          expect(v3_fields(build_groups: %w[QA Beta]).keys).not_to include(:notify)
        end

        it 'turns `all` into the all-testers switch' do
          expect(v3_fields(build_groups: %w[all QA])).to include(allow_all_testers_to_build: 'on', build_groups: 'QA')
          expect(v3_fields(build_groups: %w[all]).keys).not_to include(:build_groups)
        end
      end

      it 'sends notify only when it is on' do
        expect(v3_fields(notify: '1')[:notify]).to eq('on')
        expect(v3_fields(notify: 'off').keys).not_to include(:notify)
      end

      it 'sends sync_to_saucelabs only when it is on' do
        expect(v3_fields(sync_to_saucelabs: 'on')[:sync_to_saucelabs]).to eq('on')
        expect(v3_fields.keys).not_to include(:sync_to_saucelabs)
      end

      it 'leaves landing_page_mode, auto_update, slug and description off the wire unless set' do
        expect(v3_fields.keys).not_to include(:landing_page_mode, :auto_update, :landing_page_slug, :app_description)
        expect(v3_fields(landing_page_mode: 'closed', auto_update: 'off', landing_page_slug: 'my-app-beta', app_description: 'd'))
          .to include(landing_page_mode: 'closed', auto_update: 'off', landing_page_slug: 'my-app-beta', app_description: 'd')
      end

      it 'sends tags and metadata' do
        expect(v3_fields(tags: %w[qa nightly], metadata: { branch: 'main' })).to include(tags: 'qa,nightly', 'metadata_branch' => 'main')
      end

      it 'sends platform for a .zip, where v3 reads it, and warns that a binary ignores it' do
        tmp_zip = File.join(Dir.tmpdir, 'generic.zip')
        File.write(tmp_zip, 'zip')

        expect(v3_fields(ipa: tmp_zip, platform: 'windows')[:platform]).to eq('windows')
        expect(FastlaneCore::UI).to receive(:important).with(/ignores `platform` for .ipa, .apk and .aab/)
        expect(v3_fields(platform: 'windows').keys).not_to include(:platform)
      ensure
        FileUtils.rm_f(tmp_zip)
      end

      it 'warns when the API key would travel over http://' do
        expect(FastlaneCore::UI).to receive(:important).with(/sent unencrypted/)

        v3_fields(upload_url: 'http://your-org.testfairy.com')
      end

      it 'treats blank values as not set' do
        expect(v3_fields(app_description: ' ', landing_page_slug: '', folder: ' / ', release_notes: '', tags: [' ', ''], build_groups: [''], metadata: {}).keys)
          .to contain_exactly(:team_id, :release_notes)
      end

      it 'warns about the params v3 ignores and leaves them off the wire' do
        action::IGNORED_BY_V3.each_key do |key|
          value = { metrics: [:cpu], options: [:shake] }.fetch(key, 'something')

          expect(FastlaneCore::UI).to receive(:important).with(/API v3 ignores `#{key}`/)
          expect(v3_fields(key => value).keys).not_to include(key)
        end
      end
    end

    describe '#client_options with the 3.0 names on :legacy' do
      it 'sends them under the 2.x field names' do
        result = fields(release_notes: 'n', folder: 'ios', build_groups: %w[QA Beta])

        expect(result).to include(comment: 'n', folder_name: 'ios', testers_groups: 'QA,Beta')
        expect(result.keys).not_to include(:release_notes, :folder, :build_groups)
      end
    end

    describe '#upload_v3' do
      it 'posts to /api/v3/builds/upload with the key in X-API-Key, not in the body' do
        posted = nil
        allow(Faraday).to receive(:new).and_wrap_original do |original, *args, &block|
          connection = original.call(*args, &block)
          allow(connection).to receive(:post) do |&request|
            posted = connection.build_request(:post, &request)
            double(status: 201, body: { 'status' => 'ok' })
          end
          connection
        end

        action.upload_v3('https://your-org.testfairy.com', @tmp_ipa, "abc123\n", { team_id: '42' }, 30)

        expect(posted.path).to eq('/api/v3/builds/upload')
        expect(posted.headers['X-API-Key']).to eq('abc123')
        expect(posted.body.keys).not_to include(:api_key)
        expect(posted.body[:file]).to be_a(Faraday::Multipart::FilePart)
      end
    end

    describe 'redirects' do
      def redirected_headers(from, to)
        old_env = Faraday::Env.from(url: URI(from), request_headers: { 'X-API-Key' => 'abc123' })
        new_env = Faraday::Env.from(url: URI(to), request_headers: { 'X-API-Key' => 'abc123' })
        action.send(:drop_api_key_on_other_host, old_env, new_env)
        new_env[:request_headers]
      end

      it 'drops the API key when a redirect leaves the host' do
        expect(redirected_headers('https://your-org.testfairy.com/api/v3/builds/upload', 'https://elsewhere.example/x')).not_to include('X-API-Key')
        expect(redirected_headers('https://your-org.testfairy.com/a', 'http://your-org.testfairy.com/a')).not_to include('X-API-Key')
        expect(redirected_headers('https://your-org.testfairy.com/a', 'https://your-org.testfairy.com:8443/a')).not_to include('X-API-Key')
      end

      it 'keeps the API key on a redirect within the same host' do
        expect(redirected_headers('https://your-org.testfairy.com/a', 'https://your-org.testfairy.com/b')).to include('X-API-Key' => 'abc123')
      end
    end

    describe '#upload_error_message' do
      {
        { 'error' => 'team_id is required.', 'error_code' => 'team_id_required' } => 'code team_id_required: team_id is required.',
        { 'error' => 'platform_mismatch', 'message' => 'Wrong platform.' } => 'code platform_mismatch: Wrong platform.',
        { 'error' => 'Access denied.' } => 'HTTP 403: Access denied.'
      }.each do |body, expected|
        it "reads #{body.keys.join(' + ')}" do
          expect(action.upload_error_message(double(status: 403, body: body))).to end_with(expected)
        end
      end
    end

    describe '#with_legacy_keys' do
      let(:token) { 'a' * 32 }
      let(:build) do
        { 'id' => 7, 'project_id' => 3, 'team_id' => 42, 'appName' => 'Demo', 'version' => '1.0', 'platform' => 'ios',
          'file_size' => 10, 'tags' => ['qa'], 'metadata' => { 'branch' => 'main' }, 'install_url' => "https://your-org.testfairy.com/install/#{token}",
          'landing_page_slug' => nil, 'landing_page_url' => nil, 'landing_page_mode' => 'closed', 'app_description' => nil }
      end

      before { allow(FastlaneCore::UI).to receive(:important) }

      it 'keeps the v3 response and adds the 2.x keys' do
        body = { 'status' => 'ok', 'build' => build, 'invalid_groups' => [], 'invalid_build_groups' => ['Typo'] }

        expect(action.with_legacy_keys(body)).to include(
          'status' => 'ok', 'build' => build, 'invalid_build_groups' => ['Typo'],
          'build_id' => '7', 'project_id' => '3', 'team_id' => '42', 'app_name' => 'Demo', 'app_version' => '1.0', 'platform' => 'iOS',
          'build_url' => 'https://your-org.testfairy.com/projects/3', 'invite_testers_url' => 'https://your-org.testfairy.com/projects/3',
          'app_url' => "https://your-org.testfairy.com/install/#{token}/download", 'icon_url' => "https://your-org.testfairy.com/install/#{token}/icon",
          'build_specific_landing_page_url' => "https://your-org.testfairy.com/install/#{token}",
          'landing_page_url' => '', 'download_page_url' => '', 'community_token' => '', 'app_description' => '',
          'tags' => ['qa'], 'metadata' => { 'branch' => 'main' }, 'landing_page_mode' => 'closed',
          'options' => '', 'has_testfairy_sdk' => false, 'attachments' => nil, 'symbols_download_url' => nil
        )
      end

      it 'links the symbols download when the build has symbols' do
        expect(action.with_legacy_keys('status' => 'ok', 'build' => build.merge('has_symbols' => true))['symbols_download_url'])
          .to eq('https://your-org.testfairy.com/api/v3/builds/7/symbols/download')
      end

      it 'leaves a response without a build untouched' do
        expect(action.with_legacy_keys('status' => 'ok')).to eq('status' => 'ok')
      end

      it 'takes the landing page from the slug and leaves token-only links empty' do
        slugged = build.merge('install_url' => 'https://your-org.testfairy.com/install/my-app-beta?build=7', 'landing_page_slug' => 'my-app-beta',
                              'landing_page_url' => 'https://your-org.testfairy.com/install/my-app-beta')

        expect(action.with_legacy_keys('status' => 'ok', 'build' => slugged)).to include(
          'landing_page_url' => 'https://your-org.testfairy.com/install/my-app-beta', 'download_page_url' => 'https://your-org.testfairy.com/install/my-app-beta',
          'community_token' => 'my-app-beta', 'build_specific_landing_page_url' => 'https://your-org.testfairy.com/install/my-app-beta?build=7',
          'app_url' => nil, 'icon_url' => nil
        )
      end

      describe 'deprecated 2.x keys' do
        let(:response) { action.with_legacy_keys('status' => 'ok', 'build' => build) }

        it 'warns once per key a lane reads, naming the v3 field' do
          expect(FastlaneCore::UI).to receive(:important).with('Response key `build_id` is deprecated — read `build.id` instead.').once

          expect(response['build_id']).to eq('7')
          expect(response.fetch('build_id')).to eq('7')
        end

        it 'warns on dig too' do
          expect(FastlaneCore::UI).to receive(:important).with('Response key `metadata` is deprecated — read `build.metadata` instead.')

          expect(response.dig('metadata', 'branch')).to eq('main')
        end

        it 'says when a key has no v3 equivalent' do
          expect(FastlaneCore::UI).to receive(:important).with(/`app_url` is deprecated and has no API v3 equivalent/)

          response['app_url']
        end

        it 'stays quiet for the v3 keys and when the response is printed' do
          expect(FastlaneCore::UI).not_to receive(:important)

          response['build']['install_url']
          response['status']
          JSON.pretty_generate(response)
        end
      end
    end
  end

  describe '#is_supported?' do
    it 'supports iOS' do
      expect(action.is_supported?(:ios)).to be(true)
    end

    it 'supports Android' do
      expect(action.is_supported?(:android)).to be(true)
    end

    it 'does not support Mac' do
      expect(action.is_supported?(:mac)).to be(false)
    end
  end
end
