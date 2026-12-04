require_relative "test_helper"

class TranslateTest < Minitest::Test
  include WhooshTestHelpers

  INDONESIAN = {
    "unauthorized" => "Silakan masuk lagi.",
    "validation_failed" => "Ada isian yang salah.",
    "field.required" => "wajib diisi",
    "field.min" => "minimal %{min}",
    "field.integer" => "harus bilangan bulat",
    "not_found.endpoint" => "Alamat tidak ditemukan."
  }.freeze

  class ThingsAPI < Whoosh::API
    version 1

    post "/things" do
      public!
      params do
        required :name, :string
        required :count, :integer, min: 1
      end
      returns { field :name, :string }
      handle { |p| { name: p[:name] } }
    end

    get "/things/mine" do
      authorize { true }
      returns { field :name, :string }
      handle { { name: "x" } }
    end

    get "/things/closed" do
      public!
      returns { field :name, :string }
      handle { not_found!("Toko tutup.") }
    end
  end

  def setup
    configure_whoosh!
    Whoosh.configure do |c|
      c.error_format = :problem
      c.translate = lambda do |key, vars, request|
        next unless request.header("accept-language").to_s.start_with?("id")

        INDONESIAN[key]&.then { |text| format(text, **vars) }
      end
    end
  end

  def teardown = Whoosh.reset_config!

  def id = { "Accept-Language" => "id-ID" }

  def test_whooshs_own_messages_follow_the_language
    _, _, body = request(ThingsAPI, :get, "/v1/things/mine", headers: id)
    assert_equal "Silakan masuk lagi.", body["detail"]
    assert_equal "unauthorized", body["code"]

    _, _, body = request(ThingsAPI, :post, "/v1/things", body: { count: 0 }, headers: id)
    assert_equal "Ada isian yang salah.", body["detail"]
    assert_equal({ "name" => [ "wajib diisi" ], "count" => [ "minimal 1" ] }, body["errors"])

    _, _, body = request(ThingsAPI, :post, "/v1/things", body: { name: "a", count: "x" }, headers: id)
    assert_equal [ "harus bilangan bulat" ], body["errors"]["count"]

    _, _, body = request(ThingsAPI, :get, "/v1/nope", headers: id)
    assert_equal "Alamat tidak ditemukan.", body["detail"]
  end

  def test_english_stays_when_translate_returns_nil
    _, _, body = request(ThingsAPI, :post, "/v1/things", body: { count: 0 })
    assert_equal "Some fields are invalid.", body["detail"]
    assert_equal({ "name" => [ "is required" ], "count" => [ "must be at least 1" ] }, body["errors"])
  end

  def test_the_apps_own_messages_are_left_alone
    _, _, body = request(ThingsAPI, :get, "/v1/things/closed", headers: id)
    assert_equal "Toko tutup.", body["detail"]
  end

  def test_a_failing_translate_keeps_the_english
    Whoosh.configure { |c| c.translate = ->(*) { raise "boom" } }
    status, _, body = request(ThingsAPI, :get, "/v1/things/mine", headers: id)
    assert_equal 401, status
    assert_equal "Sign in or send a valid token.", body["detail"]
  end
end
