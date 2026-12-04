module Whoosh
  class Error < StandardError; end

  # Raised while defining endpoints: a misconfigured endpoint stops the app
  # from booting instead of failing open in production.
  class DefinitionError < Error; end

  # Every HTTP error renders as the same envelope:
  #   { "error": { "code": "...", "message": "...", "details": {...}, "request_id": "..." } }
  # or, with config.error_format = :problem, as RFC 9457 problem details:
  #   { "type": "about:blank", "title": "Not Found", "status": 404, "detail": "...", "code": "...", "request_id": "..." }
  class HTTPError < Error
    # HTTP reason phrases (RFC 9110). With type "about:blank" the title has to be the phrase for the status.
    TITLES = { 400 => "Bad Request", 401 => "Unauthorized", 402 => "Payment Required", 403 => "Forbidden",
               404 => "Not Found", 405 => "Method Not Allowed", 409 => "Conflict", 410 => "Gone",
               413 => "Content Too Large", 415 => "Unsupported Media Type", 422 => "Unprocessable Content",
               429 => "Too Many Requests", 500 => "Internal Server Error", 502 => "Bad Gateway",
               503 => "Service Unavailable", 504 => "Gateway Timeout" }.freeze

    attr_reader :status, :code, :details, :headers, :extra

    # extra: more data for the client, such as the current state of a record on a 409.
    # It is sent as given, so pass it through a schema yourself: extra: { order: OrderSchema.dump(order) }
    def initialize(message = nil, status: 500, code: "internal_error", details: nil, headers: {}, extra: nil,
                   default_message: false, message_key: nil)
      @default = message.nil? || default_message || !message_key.nil?
      @message_key = message_key
      @status = status
      @code = code
      @details = details
      @extra = extra
      @headers = headers
      super(message || default_message)
    end

    def default_message = "Something went wrong."

    # True when the message is Whoosh's own English text, not one the app gave: config.translate may replace it.
    def default? = @default

    # What config.translate is asked for: a key of Whoosh's own text, else the error code.
    def message_key = @message_key || code

    def to_h
      body = { code: code, message: message }
      body[:details] = details if details && !details.empty?
      body[:extra] = extra if extra && !extra.empty?
      body
    end

    # RFC 9457. `code` and `errors` (field errors) are extension members.
    def to_problem
      body = { type: "about:blank", title: TITLES.fetch(status, "Error"), status: status, detail: message, code: code }
      body[:errors] = details if details && !details.empty?
      # extra becomes extension members; it can never replace a member Whoosh sets.
      extra ? extra.to_h.transform_keys(&:to_sym).except(:request_id).merge(body) : body
    end
  end

  {
    BadRequest: [400, "bad_request", "The request couldn't be read."],
    Unauthorized: [401, "unauthorized", "Sign in or send a valid token."],
    Forbidden: [403, "forbidden", "You don't have permission to do that."],
    NotFound: [404, "not_found", "Not found."],
    MethodNotAllowed: [405, "method_not_allowed", "This path doesn't accept that method."],
    Conflict: [409, "conflict", "The request conflicts with the current state."],
    PayloadTooLarge: [413, "payload_too_large", "The request body is too large."],
    UnsupportedMediaType: [415, "unsupported_media_type", "Send the body as application/json."],
    UnprocessableEntity: [422, "validation_failed", "Some fields are invalid."],
    TooManyRequests: [429, "rate_limited", "Too many requests. Try again later."],
    InternalError: [500, "internal_error", "Something went wrong."]
  }.each do |name, (status, code, message)|
    klass = Class.new(HTTPError) do
      define_method(:initialize) do |msg = nil, details: nil, headers: {}, code: nil, extra: nil, message_key: nil|
        super(msg || message, status: status, code: code || self.class::CODE, details: details, headers: headers, extra: extra,
                              default_message: msg.nil?, message_key: message_key)
      end
    end
    klass.const_set(:STATUS, status)
    klass.const_set(:CODE, code)
    const_set(name, klass)
  end

  # Input that fails its schema. details maps field paths to messages:
  #   { "items[0].quantity" => ["must be at least 1"] }
  class ValidationError < UnprocessableEntity
    def initialize(errors, message = nil)
      super(message, details: errors)
    end

    def errors = details
  end
end
