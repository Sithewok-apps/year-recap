# frozen_string_literal: true

# Store setup for one app, driven by fastlane/release.yml. Used by the `status` and `setup_store` lanes.
#
# Safety rules built into this file:
#   * Every change goes through Client#write, which refuses anything not in WRITES / PATCH_ATTRS below.
#     There is no DELETE, no review submission, no release request, and no app name / bundle id / version
#     number change anywhere in this file.
#   * DRY_RUN is on unless the environment says exactly DRY_RUN=false. In a dry run nothing is sent
#     except GET requests.
#   * An API error stops the run and prints Apple's own error text. Nothing is retried.
#
# Endpoints and attribute names were checked against Apple's App Store Connect OpenAPI specification 4.6.1
# (https://developer.apple.com/sample-code/app-store-connect/app-store-connect-openapi-specification.zip).
# The doc page for each endpoint is listed in the factory README.

require "json"
require "net/http"
require "uri"
require "yaml"
require "date"
require "digest"
require "bigdecimal"

module StoreSetup
  HOST = "api.appstoreconnect.apple.com"

  # The only writes this file can make: [HTTP method, path pattern].
  WRITES = [
    ["POST",  %r{\A/v1/appPriceSchedules\z}],
    ["POST",  %r{\A/v2/appAvailabilities\z}],
    ["PATCH", %r{\A/v1/territoryAvailabilities/[^/]+\z}],
    ["PATCH", %r{\A/v1/ageRatingDeclarations/[^/]+\z}],
    ["PATCH", %r{\A/v1/apps/[^/]+\z}],
    ["PATCH", %r{\A/v1/appStoreVersions/[^/]+\z}],
    ["PATCH", %r{\A/v1/appStoreVersions/[^/]+/relationships/build\z}],
    ["PATCH", %r{\A/v1/appStoreReviewDetails/[^/]+\z}],
    ["POST",  %r{\A/v2/inAppPurchases\z}],
    ["PATCH", %r{\A/v2/inAppPurchases/[^/]+\z}],
    ["POST",  %r{\A/v1/inAppPurchaseLocalizations\z}],
    ["POST",  %r{\A/v1/inAppPurchasePriceSchedules\z}],
    ["POST",  %r{\A/v1/inAppPurchaseAvailabilities\z}],
    ["POST",  %r{\A/v1/inAppPurchaseAppStoreReviewScreenshots\z}],
    ["PATCH", %r{\A/v1/inAppPurchaseAppStoreReviewScreenshots/[^/]+\z}]
  ].freeze

  # Age rating questions (AgeRatingDeclarationUpdateRequest, spec 4.6.1). Yes/no questions default to false,
  # level questions default to "NONE". Levels are NONE, INFREQUENT or FREQUENT.
  AGE_BOOL = %w[
    advertising ageAssurance datingAndRelationships gambling healthOrWellnessTopics lootBox messagingAndChat
    parentalControls sharedLocation socialMedia socialMediaAgeRestricted unrestrictedWebAccess userGeneratedContent
  ].freeze
  AGE_LEVEL = %w[
    alcoholTobaccoOrDrugUseOrReferences contests gamblingSimulated gunsOrOtherWeapons medicalOrTreatmentInformation
    profanityOrCrudeHumor sexualContentGraphicAndNudity sexualContentOrNudity horrorOrFearThemes
    matureOrSuggestiveThemes violenceCartoonOrFantasy violenceRealisticProlongedGraphicOrSadistic violenceRealistic
  ].freeze
  AGE_LEVELS = %w[NONE INFREQUENT FREQUENT].freeze
  # Only set when release.yml names them. Left alone otherwise.
  AGE_OPTIONAL = %w[kidsAgeBand ageRatingOverrideV2 koreaAgeRatingOverride developerAgeRatingInfoUrl].freeze

  # For PATCH requests: the only attributes each resource type may carry.
  PATCH_ATTRS = {
    "territoryAvailabilities" => %w[available],
    "ageRatingDeclarations" => (AGE_BOOL + AGE_LEVEL + AGE_OPTIONAL),
    "apps" => %w[contentRightsDeclaration],
    "appStoreVersions" => %w[copyright],
    "appStoreReviewDetails" => %w[contactFirstName contactLastName contactPhone contactEmail],
    "inAppPurchases" => %w[reviewNote],
    "inAppPurchaseAppStoreReviewScreenshots" => %w[uploaded sourceFileChecksum],
    "builds" => []
  }.freeze

  IAP_TYPES = %w[CONSUMABLE NON_CONSUMABLE NON_RENEWING_SUBSCRIPTION].freeze
  DEFAULT_TERRITORIES = %w[USA CAN GBR AUS NZL IND SGP ZAF].freeze
  CONTACT_ENV = {
    "contactFirstName" => "REVIEW_FIRST_NAME", "contactLastName" => "REVIEW_LAST_NAME",
    "contactPhone" => "REVIEW_PHONE", "contactEmail" => "REVIEW_EMAIL"
  }.freeze

  class ApiError < StandardError; end
  class ConfigError < StandardError; end

  def self.dry_run?(env = ENV)
    env["DRY_RUN"].to_s.strip.downcase != "false"
  end

  def self.money(value)
    BigDecimal(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  # Reads release.yml, fills defaults and stops on anything it does not understand.
  def self.load_config(path)
    raise ConfigError, "#{path} not found" unless File.file?(path)

    raw = YAML.safe_load(File.read(path)) || {}
    raise ConfigError, "release.yml must be a mapping" unless raw.is_a?(Hash)

    unknown = raw.keys - %w[app age_rating privacy screenshots in_app_purchases]
    raise ConfigError, "release.yml: unknown top-level keys #{unknown.join(', ')}" unless unknown.empty?

    app = raw["app"] || {}
    unknown = app.keys - %w[bundle_id version price base_territory territories copyright uses_third_party_content]
    raise ConfigError, "release.yml app: unknown keys #{unknown.join(', ')}" unless unknown.empty?
    %w[bundle_id version].each do |k|
      raise ConfigError, "release.yml app.#{k} is required" if app[k].to_s.strip.empty?
    end

    cfg = {
      "bundle_id" => app["bundle_id"].to_s, "version" => app["version"].to_s,
      "price" => money(app.fetch("price", 0)), "base_territory" => (app["base_territory"] || "USA").to_s,
      "territories" => (app["territories"] || DEFAULT_TERRITORIES).map(&:to_s).uniq,
      # The copyright line names the legal owner (a person until the company exists). Kept out of the
      # public repo: set it in release.yml only for a company, or with the optional STORE_COPYRIGHT secret.
      "copyright" => (ENV["STORE_COPYRIGHT"].to_s.strip.empty? ? app["copyright"].to_s : ENV["STORE_COPYRIGHT"].to_s.strip),
      "uses_third_party_content" => app.fetch("uses_third_party_content", false),
      "age_rating" => raw["age_rating"] || {},
      "data_collected" => (raw["privacy"] || {}).fetch("data_collected", false),
      "required_screenshots" => ((raw["screenshots"] || {})["required"] || ["APP_IPHONE_67"]).map(&:to_s),
      "iaps" => []
    }
    raise ConfigError, "release.yml app.price must be a number" if cfg["price"].nil? || cfg["price"].negative?
    raise ConfigError, "release.yml app.territories must not be empty" if cfg["territories"].empty?
    unless [true, false].include?(cfg["uses_third_party_content"])
      raise ConfigError, "release.yml app.uses_third_party_content must be true or false"
    end

    cfg["age_rating"].each do |k, v|
      if AGE_BOOL.include?(k)
        raise ConfigError, "release.yml age_rating.#{k} must be true or false" unless [true, false].include?(v)
      elsif AGE_LEVEL.include?(k)
        raise ConfigError, "release.yml age_rating.#{k} must be one of #{AGE_LEVELS.join(', ')}" unless AGE_LEVELS.include?(v)
      elsif !AGE_OPTIONAL.include?(k)
        raise ConfigError, "release.yml age_rating: unknown question #{k}"
      end
    end

    (raw["in_app_purchases"] || []).each do |p|
      unknown = p.keys - %w[product_id type reference_name family_sharable price review_note review_screenshot localizations]
      raise ConfigError, "release.yml in_app_purchases: unknown keys #{unknown.join(', ')}" unless unknown.empty?
      %w[product_id type reference_name price].each do |k|
        raise ConfigError, "release.yml in_app_purchases: #{k} is required" if p[k].to_s.strip.empty?
      end
      raise ConfigError, "release.yml: purchase type must be one of #{IAP_TYPES.join(', ')}" unless IAP_TYPES.include?(p["type"])
      price = money(p["price"])
      raise ConfigError, "release.yml: purchase price must be a positive number" if price.nil? || !price.positive?
      locs = p["localizations"] || {}
      locs.each do |locale, l|
        raise ConfigError, "release.yml: purchase localization #{locale} needs a name" if !l.is_a?(Hash) || l["name"].to_s.empty?
      end
      cfg["iaps"] << {
        "product_id" => p["product_id"].to_s, "type" => p["type"], "reference_name" => p["reference_name"].to_s,
        "family_sharable" => p.fetch("family_sharable", false) == true, "price" => price,
        "review_note" => p["review_note"].to_s.strip, "review_screenshot" => p["review_screenshot"],
        "localizations" => locs
      }
    end
    cfg
  end

  # Thin JSON client for api.appstoreconnect.apple.com. `token` is a callable that returns a fresh JWT.
  # `transport` is a callable (method, uri, headers, body) -> [status, body]; tests replace it with a fake.
  class Client
    attr_reader :dry_run, :writes_sent

    def initialize(token:, dry_run: true, transport: nil)
      @token = token
      @dry_run = dry_run
      @transport = transport || method(:http)
      @writes_sent = 0
    end

    # Returns the parsed body, or nil when missing_ok is set and Apple answers 404.
    def get(path, query = {}, missing_ok: false)
      uri = URI::HTTPS.build(host: HOST, path: path, query: query.empty? ? nil : URI.encode_www_form(query))
      request("GET", uri, nil, missing_ok: missing_ok)
    end

    # Follows links.next and returns { "data" => [...], "included" => [...] }.
    def get_all(path, query = {}, missing_ok = false)
      uri = URI::HTTPS.build(host: HOST, path: path, query: query.empty? ? nil : URI.encode_www_form(query))
      data = []
      included = []
      50.times do
        page = request("GET", uri, nil, missing_ok: missing_ok)
        # A brand-new price schedule has no manual prices yet, and Apple answers 404: treat that as "none".
        return { "data" => data, "included" => included } if page.nil?
        data.concat(Array(page["data"]))
        included.concat(Array(page["included"]))
        nxt = page.dig("links", "next")
        return { "data" => data, "included" => included } if nxt.to_s.empty?

        uri = URI.parse(nxt)
        raise ApiError, "Refusing to follow a next-page link to #{uri.host}" unless uri.host == HOST && uri.scheme == "https"
      end
      raise ApiError, "Too many pages for #{path}"
    end

    # The single place a change can be sent from. Returns nil in a dry run.
    def write(verb, path, body)
      allowed = WRITES.any? { |m, pattern| m == verb && pattern.match?(path) }
      raise ApiError, "Blocked: #{verb} #{path} is not on the list of allowed changes" unless allowed

      data = body["data"]
      if verb == "PATCH" && data.is_a?(Hash)
        extra = (data["attributes"] || {}).keys - PATCH_ATTRS.fetch(data["type"], [])
        raise ApiError, "Blocked: #{data['type']} may not change #{extra.join(', ')}" unless extra.empty?
        raise ApiError, "Blocked: #{data['type']} may not change relationships" if data.key?("relationships")
      end
      return nil if @dry_run

      @writes_sent += 1
      request(verb, URI::HTTPS.build(host: HOST, path: path), JSON.generate(body))
    end

    # Sends one part of a reserved asset to the upload address Apple handed out. The API token is not sent here.
    def upload_part(operation, bytes)
      raise ApiError, "Blocked: upload attempted during a dry run" if @dry_run
      raise ApiError, "Unexpected upload method #{operation['method']}" unless operation["method"].to_s.upcase == "PUT"

      uri = URI.parse(operation["url"].to_s)
      raise ApiError, "Upload address is not https" unless uri.scheme == "https"

      headers = Array(operation["requestHeaders"]).to_h { |h| [h["name"], h["value"]] }
      status, text = @transport.call("PUT", uri, headers, bytes)
      raise ApiError, "Screenshot upload failed with HTTP #{status}: #{text.to_s[0, 300]}" unless (200..299).cover?(status)
    end

    private

    def request(verb, uri, body, missing_ok: false)
      headers = { "Authorization" => "Bearer #{@token.call}", "Accept" => "application/json" }
      headers["Content-Type"] = "application/json" if body
      status, text = @transport.call(verb, uri, headers, body)
      return nil if status == 404 && missing_ok
      raise ApiError, describe_error(verb, uri, status, text) unless (200..299).cover?(status)

      text.to_s.strip.empty? ? {} : JSON.parse(text)
    end

    def describe_error(verb, uri, status, text)
      lines = ["Apple refused #{verb} #{uri.path} (HTTP #{status})."]
      begin
        Array(JSON.parse(text.to_s)["errors"]).each do |e|
          where = e.dig("source", "pointer") || e.dig("source", "parameter")
          lines << "  - #{e['code']}: #{e['title']}. #{e['detail']}#{where ? " [#{where}]" : ''}"
        end
      rescue JSON::ParserError
        lines << "  #{text.to_s[0, 500]}"
      end
      lines.join("\n")
    end

    def http(verb, uri, headers, body)
      klass = { "GET" => Net::HTTP::Get, "POST" => Net::HTTP::Post, "PATCH" => Net::HTTP::Patch, "PUT" => Net::HTTP::Put }.fetch(verb)
      req = klass.new(uri.request_uri, headers)
      req.body = body if body
      res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 30, read_timeout: 120) { |h| h.request(req) }
      [res.code.to_i, res.body]
    end
  end

  # Works out what is done and what is missing, and (in setup mode) makes the changes.
  #
  # mode :status -> read only; never calls Client#write.
  # mode :setup  -> calls Client#write, which itself sends nothing when the client is in dry run.
  #
  # ids:   { app:, version:, app_info: } App Store Connect ids, found by the Fastfile.
  # facts: read-only data the Fastfile fetched through Spaceship (see Fastfile).
  class Runner
    attr_reader :items

    def initialize(client:, cfg:, ids:, mode:, facts: {}, env: ENV, root: Dir.pwd, out: $stdout)
      @c = client
      @cfg = cfg
      @ids = ids
      @mode = mode
      @facts = facts
      @env = env
      @root = root
      @out = out
      @items = []
      @territories = nil
    end

    def run_setup(attach_build: false)
      app_price
      availability
      age_rating
      rights_and_copyright
      in_app_purchases
      review_contact
      privacy
      build(attach_build)
      self
    end

    # Prices only: for an app that is already live (no editable version needed). Changes nothing else.
    def run_prices
      return ok("In-app purchases: none listed") if @cfg["iaps"].empty?

      @cfg["iaps"].each do |want|
        pid = want["product_id"]
        found = @c.get_all("/v1/apps/#{@ids[:app]}/inAppPurchasesV2", { "filter[productId]" => pid, "limit" => "200" })["data"]
        iap = found.find { |i| i.dig("attributes", "productId") == pid }
        if iap.nil?
          manual("Purchase #{pid}: not found; the prices run only changes purchases that already exist")
          next
        end
        iap_price(want, iap["id"])
      end
      self
    end

    def run_status
      listing_text
      screenshots
      build(false)
      in_app_purchases
      age_rating
      app_price
      availability
      rights_and_copyright
      privacy
      review_contact
      self
    end

    def count(kind)
      @items.count { |k, _| k == kind }
    end

    def summary
      head =
        if @mode == :status
          "Status for #{@cfg['bundle_id']} #{@cfg['version']}: #{count(:ok)} done, " \
          "#{count(:todo)} for the Store setup run, #{count(:manual)} by hand."
        elsif @c.dry_run
          "DRY RUN for #{@cfg['bundle_id']} #{@cfg['version']}: nothing was changed. " \
          "#{count(:would)} change(s) would be made, #{count(:manual)} step(s) stay by hand."
        else
          "Store setup for #{@cfg['bundle_id']} #{@cfg['version']}: #{count(:done)} change(s) made, " \
          "#{count(:manual)} step(s) stay by hand."
        end
      labels = { ok: "[ok]    ", todo: "[to do] ", would: "[would] ", done: "[done]  ", manual: "[BY HAND]" }
      ([head] + @items.map { |kind, text| "#{labels.fetch(kind)} #{text}" }).join("\n")
    end

    private

    def note(kind, text)
      @items << [kind, text]
      @out.puts("#{kind}: #{text}")
    end

    def ok(text)
      note(:ok, text)
    end

    def manual(text)
      note(:manual, text)
    end

    # One change. In status mode it is only listed. In setup mode the block runs; Client#write decides
    # whether anything is really sent. Returns the block's value (nil in status mode and in a dry run).
    def change(text)
      if @mode == :status
        note(:todo, text)
        return nil
      end
      result = yield
      note(@c.dry_run ? :would : :done, text)
      result
    end

    def ref(type, id)
      { "data" => { "type" => type, "id" => id } }
    end

    def all_territories
      @territories ||= @c.get_all("/v1/territories", "limit" => "200")["data"].map { |t| t["id"] }
    end

    # Reads the price in force today in the base territory from a manual-prices listing.
    # Returns [price or nil, clean] where clean means exactly one current price and no dated changes queued.
    def price_in_force(listing, point_rel, base)
      points = listing["included"].select { |i| i["type"].end_with?("PricePoints") }.to_h { |i| [i["id"], i] }
      today = Date.today.iso8601
      rows = listing["data"].select do |row|
        territory = row.dig("relationships", "territory", "data", "id")
        territory.nil? || territory == base
      end
      current = rows.select do |row|
        from = row.dig("attributes", "startDate")
        to = row.dig("attributes", "endDate")
        (from.nil? || from <= today) && (to.nil? || to > today)
      end
      queued = rows.any? { |row| (row.dig("attributes", "startDate") || "") > today }
      point = points[current.first&.dig("relationships", point_rel, "data", "id")]
      [StoreSetup.money(point&.dig("attributes", "customerPrice")), current.size == 1 && !queued]
    end

    def find_price_point(listing, price)
      listing["data"].find { |p| StoreSetup.money(p.dig("attributes", "customerPrice")) == price }
    end

    def usd(price)
      price.zero? ? "free" : format("%.2f", price)
    end

    # ---- a. app price -------------------------------------------------------------------------------
    def app_price
      want = @cfg["price"]
      base = @cfg["base_territory"]
      schedule = @c.get("/v1/apps/#{@ids[:app]}/appPriceSchedule", {}, missing_ok: true)
      sid = schedule&.dig("data", "id")
      if sid
        cur_base = @c.get("/v1/appPriceSchedules/#{sid}/baseTerritory").dig("data", "id")
        prices = @c.get_all("/v1/appPriceSchedules/#{sid}/manualPrices",
                            {"filter[territory]" => base, "include" => "appPricePoint,territory", "limit" => "200"}, true)
        current, clean = price_in_force(prices, "appPricePoint", base)
        return ok("App price: #{usd(want)}, base territory #{base}") if cur_base == base && clean && current == want
      end

      point = find_price_point(@c.get_all("/v1/apps/#{@ids[:app]}/appPricePoints",
                                          "filter[territory]" => base, "limit" => "200"), want)
      return manual("App price: Apple has no #{usd(want)} price point in #{base}; set the price in App Store Connect") if point.nil?

      change("App price: set to #{usd(want)} with base territory #{base} (replaces the current price schedule)") do
        @c.write("POST", "/v1/appPriceSchedules", {
          "data" => { "type" => "appPriceSchedules", "relationships" => {
            "app" => ref("apps", @ids[:app]), "baseTerritory" => ref("territories", base),
            "manualPrices" => { "data" => [{ "type" => "appPrices", "id" => "${price1}" }] }
          } },
          "included" => [{ "type" => "appPrices", "id" => "${price1}", "attributes" => { "startDate" => nil },
                           "relationships" => { "appPricePoint" => ref("appPricePoints", point["id"]) } }]
        })
      end
    end

    # ---- b. availability ----------------------------------------------------------------------------
    def availability
      want = @cfg["territories"]
      unknown = want - all_territories
      raise ConfigError, "release.yml: Apple does not know these territory codes: #{unknown.join(', ')}" unless unknown.empty?

      current = @c.get("/v1/apps/#{@ids[:app]}/appAvailabilityV2", {}, missing_ok: true)
      aid = current&.dig("data", "id")
      if aid.nil?
        change("Availability: first set-up, ON in #{want.join(', ')} and OFF in the other " \
               "#{all_territories.size - want.size} territories; new territories stay off") do
          rows = all_territories.map do |t|
            { "type" => "territoryAvailabilities", "id" => "${#{t}}", "attributes" => { "available" => want.include?(t) },
              "relationships" => { "territory" => ref("territories", t) } }
          end
          @c.write("POST", "/v2/appAvailabilities", {
            "data" => { "type" => "appAvailabilities", "attributes" => { "availableInNewTerritories" => false },
                        "relationships" => {
                          "app" => ref("apps", @ids[:app]),
                          "territoryAvailabilities" => { "data" => rows.map { |r| r.slice("type", "id") } }
                        } },
            "included" => rows
          })
        end
        return
      end

      rows = @c.get_all("/v2/appAvailabilities/#{aid}/territoryAvailabilities", "include" => "territory", "limit" => "200")["data"]
      by_territory = {}
      rows.each do |row|
        territory = row.dig("relationships", "territory", "data", "id")
        raise ApiError, "Availability: Apple's answer did not say which territory row #{row['id']} belongs to" if territory.nil?

        by_territory[territory] = row
      end
      absent = want - by_territory.keys
      unless absent.empty?
        manual("Availability: #{absent.join(', ')} not offered for this app by Apple; switch on in App Store Connect")
      end
      turn_on = (want & by_territory.keys).reject { |t| by_territory[t].dig("attributes", "available") == true }
      turn_off = (by_territory.keys - want).select { |t| by_territory[t].dig("attributes", "available") == true }
      if turn_on.empty? && turn_off.empty? && absent.empty?
        ok("Availability: exactly #{want.join(', ')}")
      end
      { true => turn_on, false => turn_off }.each do |flag, list|
        next if list.empty?

        change("Availability: switch #{flag ? 'ON' : 'OFF'} #{list.size} territories: #{list.sort.join(', ')}") do
          list.each do |t|
            @c.write("PATCH", "/v1/territoryAvailabilities/#{by_territory[t]['id']}", {
              "data" => { "type" => "territoryAvailabilities", "id" => by_territory[t]["id"],
                          "attributes" => { "available" => flag } }
            })
          end
        end
      end
      if current.dig("data", "attributes", "availableInNewTerritories") == true
        manual("Availability: 'new countries automatically' is ON and the API cannot switch it off; " \
               "untick it under Pricing and Availability")
      end
    end

    # ---- c. age rating ------------------------------------------------------------------------------
    def age_rating
      return manual("Age rating: no editable app information found; answer the questions in App Store Connect") if @ids[:app_info].nil?

      decl = @c.get("/v1/appInfos/#{@ids[:app_info]}/ageRatingDeclaration")["data"]
      have = decl["attributes"] || {}
      want = AGE_BOOL.to_h { |k| [k, false] }.merge(AGE_LEVEL.to_h { |k| [k, "NONE"] }).merge(@cfg["age_rating"])
      # Only touch questions Apple's own answer lists, so an API change cannot make us guess.
      diff = want.select { |k, v| have.key?(k) && have[k] != v }
      not_offered = @cfg["age_rating"].keys.reject { |k| have.key?(k) }
      unless not_offered.empty?
        manual("Age rating: Apple's answer has no question called #{not_offered.join(', ')}; set by hand")
      end
      new_questions = have.select { |k, v| v.nil? && !want.key?(k) && !AGE_OPTIONAL.include?(k) && k != "ageRatingOverride" }.keys
      unless new_questions.empty?
        manual("Age rating: unanswered question(s) this factory does not know: #{new_questions.join(', ')}")
      end
      return ok("Age rating: all #{want.size} answers match release.yml") if diff.empty? && not_offered.empty?
      return if diff.empty?

      change("Age rating: set #{diff.map { |k, v| "#{k}=#{v}" }.join(', ')}") do
        @c.write("PATCH", "/v1/ageRatingDeclarations/#{decl['id']}", {
          "data" => { "type" => "ageRatingDeclarations", "id" => decl["id"], "attributes" => diff }
        })
      end
    end

    # ---- d. content rights and copyright -------------------------------------------------------------
    def rights_and_copyright
      want = @cfg["uses_third_party_content"] ? "USES_THIRD_PARTY_CONTENT" : "DOES_NOT_USE_THIRD_PARTY_CONTENT"
      have = @c.get("/v1/apps/#{@ids[:app]}").dig("data", "attributes", "contentRightsDeclaration")
      if have == want
        ok("Content rights: #{want}")
      else
        change("Content rights: set #{want} (now #{have.inspect})") do
          @c.write("PATCH", "/v1/apps/#{@ids[:app]}", {
            "data" => { "type" => "apps", "id" => @ids[:app], "attributes" => { "contentRightsDeclaration" => want } }
          })
        end
      end

      have = @c.get("/v1/appStoreVersions/#{@ids[:version]}").dig("data", "attributes", "copyright")
      if @cfg["copyright"].strip.empty?
        return ok("Copyright: #{have}") unless have.to_s.strip.empty?
        return manual("Copyright: type the year and the legal owner's name on the version page (or set the STORE_COPYRIGHT secret)")
      end
      return ok("Copyright: #{have}") if have == @cfg["copyright"]

      change("Copyright: set #{@cfg['copyright'].inspect} (now #{have.inspect})") do
        @c.write("PATCH", "/v1/appStoreVersions/#{@ids[:version]}", {
          "data" => { "type" => "appStoreVersions", "id" => @ids[:version], "attributes" => { "copyright" => @cfg["copyright"] } }
        })
      end
    end

    # ---- e. in-app purchases -------------------------------------------------------------------------
    def in_app_purchases
      return ok("In-app purchases: none listed in release.yml") if @cfg["iaps"].empty?

      @cfg["iaps"].each { |want| in_app_purchase(want) }
      manual("In-app purchases: on the version page, add the purchase(s) under 'In-App Purchases and Subscriptions' " \
             "before the submit tap (a first purchase must go to review together with a version)")
    end

    def in_app_purchase(want)
      pid = want["product_id"]
      found = @c.get_all("/v1/apps/#{@ids[:app]}/inAppPurchasesV2", "filter[productId]" => pid, "limit" => "200")["data"]
      iap = found.find { |i| i.dig("attributes", "productId") == pid }

      if iap.nil?
        created = change("Purchase #{pid}: create (#{want['type']}, reference name #{want['reference_name'].inspect}, " \
                         "family sharing #{want['family_sharable'] ? 'on' : 'off'})") do
          attributes = { "name" => want["reference_name"], "productId" => pid, "inAppPurchaseType" => want["type"],
                         "familySharable" => want["family_sharable"] }
          attributes["reviewNote"] = want["review_note"] unless want["review_note"].empty?
          @c.write("POST", "/v2/inAppPurchases", {
            "data" => { "type" => "inAppPurchases", "attributes" => attributes,
                        "relationships" => { "app" => ref("apps", @ids[:app]) } }
          })
        end
        iap = created&.dig("data")
        if iap.nil?
          # Status mode or dry run: the purchase does not exist yet, so list what would follow.
          kind = @mode == :status ? :todo : :would
          want["localizations"].each_key { |locale| note(kind, "Purchase #{pid}: add #{locale} display name and description") }
          note(kind, "Purchase #{pid}: set price #{usd(want['price'])} (base territory #{@cfg['base_territory']})")
          note(kind, "Purchase #{pid}: make available in all territories")
          note(kind, "Purchase #{pid}: upload review screenshot #{want['review_screenshot']}") if want["review_screenshot"]
          return
        end
      else
        state = iap.dig("attributes", "state")
        ok("Purchase #{pid}: exists, state #{state}")
        if iap.dig("attributes", "inAppPurchaseType") != want["type"]
          manual("Purchase #{pid}: type is #{iap.dig('attributes', 'inAppPurchaseType')}, release.yml says #{want['type']}; " \
                 "a type cannot be changed")
        end
        if iap.dig("attributes", "name") != want["reference_name"]
          manual("Purchase #{pid}: reference name is #{iap.dig('attributes', 'name').inspect}; left as it is (never renamed)")
        end
        if iap.dig("attributes", "familySharable") != want["family_sharable"]
          manual("Purchase #{pid}: family sharing differs from release.yml; left as it is (it cannot be switched off once on)")
        end
        if !want["review_note"].empty? && iap.dig("attributes", "reviewNote").to_s.strip != want["review_note"]
          change("Purchase #{pid}: update the review note") do
            @c.write("PATCH", "/v2/inAppPurchases/#{iap['id']}", {
              "data" => { "type" => "inAppPurchases", "id" => iap["id"], "attributes" => { "reviewNote" => want["review_note"] } }
            })
          end
        end
      end

      iap_localizations(want, iap["id"])
      iap_price(want, iap["id"])
      iap_availability(want, iap["id"])
      iap_screenshot(want, iap["id"])
    end

    def iap_localizations(want, id)
      pid = want["product_id"]
      have = @c.get_all("/v2/inAppPurchases/#{id}/inAppPurchaseLocalizations", "limit" => "200")["data"]
                .to_h { |l| [l.dig("attributes", "locale"), l["attributes"]] }
      want["localizations"].each do |locale, text|
        if have[locale].nil?
          change("Purchase #{pid}: add #{locale} display name #{text['name'].inspect} and description") do
            attributes = { "name" => text["name"], "locale" => locale }
            attributes["description"] = text["description"] unless text["description"].to_s.empty?
            @c.write("POST", "/v1/inAppPurchaseLocalizations", {
              "data" => { "type" => "inAppPurchaseLocalizations", "attributes" => attributes,
                          "relationships" => { "inAppPurchaseV2" => ref("inAppPurchases", id) } }
            })
          end
        elsif have[locale]["name"] == text["name"] && have[locale]["description"].to_s == text["description"].to_s
          ok("Purchase #{pid}: #{locale} display name and description")
        else
          manual("Purchase #{pid}: #{locale} display name or description differs from release.yml; left as it is " \
                 "(existing purchases are never renamed); edit in App Store Connect if the change is wanted")
        end
      end
    end

    def iap_price(want, id)
      pid = want["product_id"]
      base = @cfg["base_territory"]
      schedule = @c.get("/v2/inAppPurchases/#{id}/iapPriceSchedule", {}, missing_ok: true)
      sid = schedule&.dig("data", "id")
      if sid
        cur_base = @c.get("/v1/inAppPurchasePriceSchedules/#{sid}/baseTerritory", {}, missing_ok: true)&.dig("data", "id")
        prices = @c.get_all("/v1/inAppPurchasePriceSchedules/#{sid}/manualPrices",
                            {"filter[territory]" => base, "include" => "inAppPurchasePricePoint,territory", "limit" => "200"}, true)
        current, clean = price_in_force(prices, "inAppPurchasePricePoint", base)
        return ok("Purchase #{pid}: price #{usd(want['price'])}, base territory #{base}") if cur_base == base && clean && current == want["price"]
      end

      point = find_price_point(@c.get_all("/v2/inAppPurchases/#{id}/pricePoints",
                                          "filter[territory]" => base, "limit" => "200"), want["price"])
      if point.nil?
        return manual("Purchase #{pid}: Apple has no #{usd(want['price'])} price point in #{base}; " \
                      "pick a price in App Store Connect or change release.yml")
      end

      change("Purchase #{pid}: set price #{usd(want['price'])} with base territory #{base} (other countries follow automatically)") do
        @c.write("POST", "/v1/inAppPurchasePriceSchedules", {
          "data" => { "type" => "inAppPurchasePriceSchedules", "relationships" => {
            "inAppPurchase" => ref("inAppPurchases", id), "baseTerritory" => ref("territories", base),
            "manualPrices" => { "data" => [{ "type" => "inAppPurchasePrices", "id" => "${price1}" }] }
          } },
          "included" => [{ "type" => "inAppPurchasePrices", "id" => "${price1}", "attributes" => { "startDate" => nil },
                           "relationships" => { "inAppPurchaseV2" => ref("inAppPurchases", id),
                                                "inAppPurchasePricePoint" => ref("inAppPurchasePricePoints", point["id"]) } }]
        })
      end
    end

    def iap_availability(want, id)
      pid = want["product_id"]
      current = @c.get("/v2/inAppPurchases/#{id}/inAppPurchaseAvailability", {}, missing_ok: true)
      aid = current&.dig("data", "id")
      if aid
        have = @c.get_all("/v1/inAppPurchaseAvailabilities/#{aid}/availableTerritories", "limit" => "200")["data"].map { |t| t["id"] }
        if (all_territories - have).empty? && current.dig("data", "attributes", "availableInNewTerritories") == true
          return ok("Purchase #{pid}: available in all territories")
        end
      end
      change("Purchase #{pid}: make available in all #{all_territories.size} territories, including future ones") do
        @c.write("POST", "/v1/inAppPurchaseAvailabilities", {
          "data" => { "type" => "inAppPurchaseAvailabilities", "attributes" => { "availableInNewTerritories" => true },
                      "relationships" => {
                        "inAppPurchase" => ref("inAppPurchases", id),
                        "availableTerritories" => { "data" => all_territories.map { |t| { "type" => "territories", "id" => t } } }
                      } }
        })
      end
    end

    def iap_screenshot(want, id)
      pid = want["product_id"]
      current = @c.get("/v2/inAppPurchases/#{id}/appStoreReviewScreenshot", {}, missing_ok: true)&.dig("data")
      if current
        state = current.dig("attributes", "assetDeliveryState", "state")
        return ok("Purchase #{pid}: review screenshot uploaded") if %w[COMPLETE UPLOAD_COMPLETE].include?(state)

        return manual("Purchase #{pid}: review screenshot is in state #{state}; remove it in App Store Connect and " \
                      "run again (this factory never deletes)")
      end
      path = want["review_screenshot"]
      return manual("Purchase #{pid}: review screenshot missing; add a file path to release.yml or upload it by hand") if path.to_s.empty?

      file = File.expand_path(path, @root)
      return manual("Purchase #{pid}: review screenshot file #{path} is not in the repository yet") unless File.file?(file)

      bytes = File.binread(file)
      change("Purchase #{pid}: upload review screenshot #{path} (#{bytes.bytesize} bytes)") do
        reserved = @c.write("POST", "/v1/inAppPurchaseAppStoreReviewScreenshots", {
          "data" => { "type" => "inAppPurchaseAppStoreReviewScreenshots",
                      "attributes" => { "fileSize" => bytes.bytesize, "fileName" => File.basename(file) },
                      "relationships" => { "inAppPurchaseV2" => ref("inAppPurchases", id) } }
        })
        if reserved
          shot = reserved["data"]
          Array(shot.dig("attributes", "uploadOperations")).each do |op|
            @c.upload_part(op, bytes.byteslice(op["offset"].to_i, op["length"].to_i))
          end
          @c.write("PATCH", "/v1/inAppPurchaseAppStoreReviewScreenshots/#{shot['id']}", {
            "data" => { "type" => "inAppPurchaseAppStoreReviewScreenshots", "id" => shot["id"],
                        "attributes" => { "uploaded" => true, "sourceFileChecksum" => Digest::MD5.hexdigest(bytes) } }
          })
        end
      end
    end

    # ---- f. app privacy ------------------------------------------------------------------------------
    def privacy
      answer = @cfg["data_collected"] ? "Yes, we collect data (then fill in the data types)" : "No, we do not collect data from this app"
      manual("App privacy: Apple's API has no endpoint for the privacy answers, and it cannot be read either. " \
             "In App Store Connect: App Privacy > Get Started > \"#{answer}\" > Publish")
    end

    # ---- g. build ------------------------------------------------------------------------------------
    def build(attach)
      current = @facts[:current_build]
      newest = @facts[:newest_build]
      if newest.nil?
        return ok("Build: #{current[:number]} is attached (no newer processed build)") if current

        return manual("Build: no processed build for version #{@cfg['version']} yet; run the TestFlight workflow, wait for " \
                      "Apple's processing e-mail, then run Store setup with attach_build on")
      end
      return ok("Build: newest processed build #{newest[:number]} is attached") if current && current[:id] == newest[:id]

      text = "Build: attach build #{newest[:number]} to version #{@cfg['version']}" \
             "#{current ? " (replaces build #{current[:number]})" : ''}"
      return note(@mode == :status ? :todo : :manual, "#{text}: run Store setup with attach_build on") unless attach && @mode == :setup

      change(text) do
        @c.write("PATCH", "/v1/appStoreVersions/#{@ids[:version]}/relationships/build", ref("builds", newest[:id]))
      end
    end

    # ---- review contact (personal details; never stored in the repository) ---------------------------
    def review_contact
      detail = @c.get("/v1/appStoreVersions/#{@ids[:version]}/appStoreReviewDetail", {}, missing_ok: true)&.dig("data")
      return manual("Review information: no record yet; run the Listing workflow first") if detail.nil?

      have = detail["attributes"] || {}
      ok("Review notes: present") unless have["notes"].to_s.strip.empty?
      given = CONTACT_ENV.to_h { |attr, var| [attr, @env[var].to_s.strip] }.reject { |_, v| v.empty? }
      missing = CONTACT_ENV.keys.select { |k| have[k].to_s.strip.empty? && !given.key?(k) }
      diff = given.reject { |k, v| have[k].to_s.strip == v }
      unless diff.empty?
        # Field names only: the values are personal and must not appear in logs.
        change("Review contact: set #{diff.keys.join(', ')} from the REVIEW_* secrets") do
          @c.write("PATCH", "/v1/appStoreReviewDetails/#{detail['id']}", {
            "data" => { "type" => "appStoreReviewDetails", "id" => detail["id"], "attributes" => diff }
          })
        end
      end
      if missing.empty?
        ok("Review contact: name, phone and e-mail are filled in") if diff.empty?
      else
        manual("Review contact: #{missing.join(', ')} empty. Type them under App Review Information, or add the " \
               "secrets #{missing.map { |k| CONTACT_ENV[k] }.join(', ')} once and run Store setup")
      end
    end

    # ---- read-only checks for the status lane (facts come from the Fastfile) --------------------------
    def listing_text
      locs = @facts[:localizations] || []
      return manual("Listing text: no language found on the version; run the Listing workflow") if locs.empty?

      locs.each do |loc|
        empty = %i[description keywords support_url].select { |k| loc[k].to_s.strip.empty? }
        if empty.empty?
          ok("Listing text #{loc[:locale]}: description, keywords and support URL")
        else
          manual("Listing text #{loc[:locale]}: #{empty.join(', ')} empty; add the text files and run the Listing workflow")
        end
      end
      infos = @facts[:info_localizations] || []
      infos.each do |info|
        if info[:privacy_policy_url].to_s.strip.empty?
          manual("Listing #{info[:locale]}: privacy policy URL empty; add privacy_url.txt and run the Listing workflow")
        else
          ok("Listing #{info[:locale]}: name #{info[:name].inspect}, privacy policy URL")
        end
      end
      if @facts[:primary_category].to_s.empty?
        manual("Category: none; add primary_category.txt and run the Listing workflow")
      else
        ok("Category: #{@facts[:primary_category]}")
      end
    end

    def screenshots
      (@facts[:localizations] || []).each do |loc|
        @cfg["required_screenshots"].each do |size|
          n = (loc[:screenshots] || {})[size].to_i
          if n.positive?
            ok("Screenshots #{loc[:locale]} #{size}: #{n}")
          else
            manual("Screenshots #{loc[:locale]} #{size}: none; add PNGs under fastlane/screenshots/#{loc[:locale]}/ " \
                   "and run the Listing workflow")
          end
        end
      end
    end
  end
end
