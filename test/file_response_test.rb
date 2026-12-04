require_relative "test_helper"

class FileResponseTest < Minitest::Test
  include WhooshTestHelpers

  class ExportsAPI < Whoosh::API
    version 1

    get "/exports/orders" do
      authorize { true }
      returns :file, content_type: "text/csv; charset=utf-8"
      handle do
        attachment "orders \"2026\".csv"
        "id,total\n1,100\n"
      end
    end

    get "/exports/missing" do
      public!
      returns :file, content_type: "text/csv"
      handle { nil }
    end
  end

  def setup = configure_whoosh!
  def teardown = Whoosh.reset_config!

  def test_a_file_endpoint_sends_its_body_as_declared
    status, headers, = ExportsAPI.call(env_for(:get, "/v1/exports/orders", token: "staff-token"))
    _, _, body = ExportsAPI.call(env_for(:get, "/v1/exports/orders", token: "staff-token"))
    assert_equal 200, status
    assert_equal "text/csv; charset=utf-8", headers["content-type"]
    assert_equal %(attachment; filename="orders 2026.csv"), headers["content-disposition"]
    assert_equal "id,total\n1,100\n", body.join
  end

  def test_it_still_needs_access_and_nil_is_not_found
    assert_equal 401, ExportsAPI.call(env_for(:get, "/v1/exports/orders")).first
    assert_equal 404, ExportsAPI.call(env_for(:get, "/v1/exports/missing")).first
  end

  def test_definitions_are_checked_at_load
    assert_raises(Whoosh::DefinitionError) do
      Class.new(Whoosh::API) { get("/x") { public!; returns :file; handle { "" } } }
    end
    assert_raises(Whoosh::DefinitionError) do
      Class.new(Whoosh::API) { get("/x") { public!; returns :file, content_type: "text/csv\r\nx: y"; handle { "" } } }
    end
  end

  def test_openapi_describes_the_file
    doc = Whoosh::OpenAPI.new([ ExportsAPI ]).document
    response = doc.dig("paths", "/v1/exports/orders", "get", "responses", "200")
    assert_equal({ "type" => "string", "format" => "binary" }, response.dig("content", "text/csv; charset=utf-8", "schema"))
  end
end
