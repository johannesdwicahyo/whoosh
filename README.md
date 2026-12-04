# Whoosh

An opinionated, secure-by-default JSON API framework for Ruby. Run it on its own, or mount it inside Rails, Sinatra or Hanami and use your existing models.

> Whoosh 2 is a ground-up rewrite and shares nothing with 1.x. It is new, so expect the API to move before 3.0. The old framework is on the [`1.x` branch](https://github.com/johannesdwicahyo/whoosh/tree/1.x).

```ruby
class OrdersApi < Whoosh::API
  version 1

  get "/orders" do
    authorize { |user| user.staff? }
    params { optional :status, :string, enum: Order.statuses.keys }
    paginate
    returns OrderSchema
    handle { |p| current_user.store.orders.then { |o| p[:status] ? o.where(status: p[:status]) : o } }
  end

  post "/orders" do
    authorize { |user| user.can_sell? }
    idempotent
    params do
      required :customer_id, :integer
      required :items, :array, max_items: 50 do
        required :product_id, :integer
        required :quantity, :integer, min: 1, max: 999
      end
    end
    returns OrderSchema
    handle { |p| Orders::Create.call(p, by: current_user) }
  end
end
```

## What "secure by default" means

An endpoint can't leak data, skip auth or accept unchecked input unless you write that down:

- **Deny by default.** Every endpoint must have `authorize { ... }` or `public!`, plus `returns` and `handle`. If one is missing, the class fails to load. In Rails that means production (which eager-loads) refuses to boot and every test that touches the API fails; in development the server starts, but the API class can't load.
- **Declared input only.** Path, query and JSON body are merged and run through the `params` schema. Values are coerced and validated, and undeclared keys are dropped before the handler sees them, so mass assignment can't happen.
- **Declared output only.** Responses are serialized through the `returns` schema. A new `password_digest` column never ends up in JSON.
- **Limits everywhere:**
  - 1 MB bodies
  - JSON depth 20 and at most 1,000 keys
  - strings capped at 10,000 characters
  - arrays capped at 100 items
  - at most 100 rows per page
  - 300 requests per minute per user or IP, per endpoint
- **Rate limits apply before the 401 check**, so token guessing is throttled.
- **One error shape** for every failure, with a request ID: Whoosh's envelope, or RFC 9457 problem details. In production a 500 never includes the exception message.
- **Locked-down headers:**
  - CORS is closed until you list origins
  - `nosniff`, `DENY` framing and `no-store` caching are on
  - a restrictive CSP is set
  - HSTS is sent over HTTPS
- **Idempotency keys** let unsafe endpoints like payments be retried safely.

## Why not Grape, or Rails with rack-attack, Pundit and a serializer?

Both work, and both are far more mature than Whoosh. The difference is what happens when someone forgets a step.

| | Rails + rack-attack + Pundit + serializer | Grape | Whoosh |
| --- | --- | --- | --- |
| Endpoint with no access rule | Works, unless you added `verify_authorized`, which fails at request time | Works | Class fails to load, so production won't boot |
| Undeclared input | Dropped if you remember `permit` | Reaches the handler unless you call `declared(params)` | Always dropped |
| Undeclared output | Depends on the serializer you picked | Whatever you return, unless you use an entity | Never serialized |
| Rate limits, idempotency keys, pagination caps | Separate gems and your own code | Separate gems and your own code | Built in, on by default |
| OpenAPI | Separate gem, often written by hand | Separate gem | Generated from the same schemas |

Pick Grape or plain Rails if you need XML, file uploads, streaming or a large plugin ecosystem. Whoosh only does JSON, and it is new.

## Install

```ruby
gem "whoosh", "~> 2.0"
```

The only runtime dependency is `bigdecimal`, which Rails already pulls in. Whoosh speaks the Rack spec directly, and uses Oj for JSON when your app has it loaded.

### In Rails

```sh
bin/rails g whoosh:install
```

This creates `config/initializers/whoosh.rb`, `app/api/application_api.rb`, a status endpoint, and this route:

```ruby
# config/routes.rb
mount Whoosh.app("StatusApi", "OrdersApi"), at: "/api"
```

Pass class names as strings so development code reloading works. Every API class has to be listed here; one you leave out answers 404.

For each model you want to expose:

```sh
bin/rails g whoosh:api Orders
```

This writes `app/api/orders_api.rb` with a list and a show endpoint, `app/schemas/order_schema.rb` from the model's columns, a request spec (or an integration test when the app has no `spec/` folder), and adds `"OrdersApi"` to the mount line. Columns that look like credentials (`password_digest`, `token`, `secret` and the like) are left out of the schema. Both endpoints start open to any signed-in user, so narrow the `authorize` rules before you ship. Handlers use your Active Record models, policies and service objects as usual. In Rails:

- `RecordNotFound` becomes a 404.
- `RecordInvalid` becomes a 422 with field errors.
- `RecordNotUnique` becomes a 409.
- Rate limits and idempotency keys are stored in `Rails.cache`, so they're shared across Puma workers.

### Standalone or Sinatra

```ruby
# config.ru
require "whoosh"
require_relative "api/orders_api"
run OrdersApi                       # or: run Whoosh.app(OrdersApi, CustomersApi)
```

In Sinatra, `map("/api") { run OrdersApi }` in `config.ru`. See `examples/config.ru` for a complete app.

## Authentication

You provide one lambda that maps a request to a user (or `nil`):

```ruby
Whoosh.configure do |config|
  config.authenticate = lambda do |request|
    token = request.bearer_token
    token && ApiToken.active.find_by(digest: Digest::SHA256.hexdigest(token))&.user
  end
end
```

Store token digests, never raw tokens. `request.bearer_token` only accepts a well-formed `Authorization: Bearer ...` header.

## Endpoint DSL

| Method | Purpose |
| --- | --- |
| `public!` | Anyone may call it. Otherwise a missing user gets 401. |
| `authorize { \|user, params\| ... }` | Falsey means 403. Runs after params are parsed. |
| `params { required/optional ... }` or `params SomeSchema` | Accepted input. Path params are added as strings if you don't declare them. |
| `returns Schema`, `returns Schema, many: true`, `returns nil` | Response shape. `nil` means 204. POST defaults to 201. |
| `returns :file, content_type: "text/csv"` | A file: `handle` returns its body as a String, `attachment "name.csv"` names the download. Not with `paginate` or `idempotent`. |
| `returns { field ... }` | Inline response schema. |
| `paginate`, `paginate :cursor, by: :created_at, order: :desc`, `paginate :offset` | Adds `limit` plus `cursor` or `page`. Never runs `COUNT(*)`. |
| `idempotent`, `idempotent required: true` | Replays repeated `Idempotency-Key` requests. The same key with a different body gets 422. |
| `rate_limit 10, per: 60`, `rate_limit false` | Overrides the default limit. |
| `limits max_body_size: 8 * 1024 * 1024, max_json_keys: 300_000` | Body limits for this endpoint only, such as one that takes a large sync push. A limit left out stays at the config's value. |
| `handle { \|params\| ... }` | Returns the object(s) to serialize. Returning `nil` for a single record gives 404. |
| `summary`, `description`, `tags`, `deprecated!` | OpenAPI docs. |

Inside `authorize` and `handle` you have `current_user`, `params`, `request`, your `helpers`, and:

```ruby
status 202
header "location", "/v1/orders/#{order.id}"
not_found!  forbidden!  conflict!("Already paid")  bad_request!
invalid!(quantity: "is more than the stock left")        # 422, field errors
error!(402, "payment_required", "Top up your balance first.")
conflict!("Changed since you loaded it", extra: { order: OrderSchema.dump(order) })
```

`extra:` sends more data with an error, such as the current state of a record on a 409. It appears under `error.extra`, or as top-level members with `error_format = :problem`. It is sent as you give it, so pass records through a schema.

A rule you repeat can live in `helpers`, since `authorize` blocks can call them:

```ruby
helpers { def staff? = current_user.staff? || current_user.admin? }

get "/orders" do
  authorize { staff? }
  # ...
end
```

Class-level settings:

```ruby
class ApplicationApi < Whoosh::API
  version 1                         # /v1 prefix (declare before endpoints)
  helpers { def current_store = current_user.store }
  rescue_from(Xendit::Error) { |e| Whoosh::HTTPError.new(e.message, status: 502, code: "payment_gateway_error") }
  openapi_info title: "Wicara API", version: "1.0.0"
end
```

## Schemas

```ruby
class OrderSchema < Whoosh::Schema
  field :id, :integer
  field :number, :string
  field :total, :decimal, scale: 2          # serialized as "125000.00", never a float
  field :status, :string, enum: %w[pending paid cancelled]
  field :placed_at, :datetime, from: :created_at
  field :customer, CustomerSchema
  field :items, :array, of: LineItemSchema, from: :line_items
  field :store_name, :string, from: ->(order) { order.store.name }
end
```

- **Types:** `string text integer float decimal boolean date datetime time uuid email url array object json`.
- **Options:** `required default nullable enum min max min_length max_length min_items max_items scale format of from description example deprecated`.
- **Decimals** are strings in JSON. Give them `scale:` to match the database column: at `scale: 2`, 2000.5 goes out as `"2000.50"` and input with more decimal places is a 422. Without it, trailing zeros are dropped (`"2000.5"`).
- **Nesting:** pass a schema class, or a block (`field :address do ... end`).
- **Free-form data** needs `:json`. A bare `:object` without a schema is a definition error.
- **Strict input:** `reject_unknown!` makes unknown input keys a 422 instead of silently dropping them.

## Responses

```json
{ "data": { "id": 1, "number": "INV-1" } }
{ "data": [ ... ], "meta": { "limit": 25, "next_cursor": "WzI1XQ" } }
{ "error": { "code": "validation_failed", "message": "Some fields are invalid.",
             "details": { "items[0].quantity": ["must be at least 1"] }, "request_id": "..." } }
```

Errors can follow [RFC 9457](https://www.rfc-editor.org/rfc/rfc9457) problem details instead, sent as `application/problem+json`:

```ruby
config.error_format = :problem
```

```json
{ "type": "about:blank", "title": "Unprocessable Content", "status": 422,
  "detail": "Some fields are invalid.", "code": "validation_failed",
  "errors": { "items[0].quantity": ["must be at least 1"] }, "request_id": "..." }
```

`code`, `errors` and `request_id` are extension members, which the RFC allows. Success responses stay the same.

### Messages in the client's language

Whoosh's own messages are English. `config.translate` can replace them, per request, without touching the ones your
app writes (`not_found!("Order closed")` stays as you wrote it):

```ruby
config.translate = lambda do |key, vars, request|
  locale = request.header("accept-language").to_s.start_with?("en") ? :en : :id
  I18n.t("whoosh.#{key}", **vars, locale:, default: nil)
end
```

`key` is the error code for the whole response (`unauthorized`, `forbidden`, `not_found`, `validation_failed`,
`rate_limited`, ...), a few more specific keys for Whoosh's own texts (`not_found.endpoint`, `conflict.stale`,
`conflict.not_unique`, `bad_request.json_malformed`, ...), or `field.<rule>` for a field error with its values in
`vars`: `field.required`, `field.null`, `field.min` (`min`), `field.max` (`max`), `field.min_length` and
`field.max_length` (`count`), `field.enum` (`values`), `field.integer`, `field.number`, `field.date`, `field.email`,
and so on. Return `nil` to keep the English. The `code` sent to the client never changes, so clients can rely on it.

## Testing

Whoosh classes are Rack apps, so Rails request specs and `Rack::Test` work as they are:

```ruby
get "/api/v1/orders", headers: { "Authorization" => "Bearer #{token}" }
post "/api/v1/orders", params: { customer_id: 1, items: [] }, headers: headers, as: :json
```

To skip tokens, sign in directly. In Rails, `api_sign_in` is available in request specs and integration tests:

```ruby
api_sign_in user                 # every API request in this test is made as user
get "/api/v1/orders"
api_sign_in nil                  # signed out again
```

Rate limits and idempotency keys are kept in one store for the whole process. In Rails, Whoosh clears it and undoes `api_sign_in` before every RSpec example and every `ActiveSupport::TestCase` test. Anywhere else, include the helpers and reset them yourself:

```ruby
require "whoosh/test_helpers"
include Whoosh::TestHelpers      # api_sign_in
Whoosh::TestHelpers.reset!       # before each test
```

## Logging

With `config.logger` set (Rails sets it to `Rails.logger`), every request logs one line at info level:

```
[whoosh] GET /api/v1/orders 200 in 3.4ms request_id=21fc1a84-8a6f-43f2-a5cd-742a7abfdd3d
```

The query string is left out, because it can carry secrets. Unexpected errors are logged with their backtrace.

## OpenAPI

`OrdersApi.openapi` returns an OpenAPI 3.1 document built from the same schemas. Set `config.openapi = true` (or `:authenticated`) to serve it at `/openapi.json`. It's off by default.

## Performance

Whoosh's own work, with auth, rate limiting, param validation and serialization, takes about **7 µs** for one record and about **26 µs** for 25, measured in-process on Ruby 3.4 with YJIT (`rake bench`). Routes compile into a segment tree at boot. Schemas are plain Ruby objects with no per-request metaprogramming. JSON goes through Oj when available.

Over HTTP, the same two endpoints written in Whoosh, Grape (with grape-entity) and a plain Rails API controller, all in one Puma process (`rake bench:http`):

| Requests per second | 1 record | 25 records |
|---|---|---|
| **Mounted in a Rails app** | | |
| Whoosh | 5,000 | 4,500 |
| Rails controller | 4,650 | 4,450 |
| Grape | 4,550 | 3,050 |
| Empty response through Rails | 5,800 | |
| **Straight on Puma, no Rails** | | |
| Whoosh | 18,000 | 13,600 |
| Grape | 13,900 | 6,400 |
| Empty response | 31,000 | |

Ruby 3.4.3 with YJIT, Puma with 5 threads, wrk with 16 connections, Apple M4 Pro, no database. Whoosh is the only one of the three doing rate limiting in this test.

What to take from it: inside Rails, the Rails middleware stack costs more than any of the three, so Whoosh is about 8% ahead of a hand-written controller on a small response and level with it on a list. You get the validation, rate limiting and output schemas for free, not a faster app. Against Grape the gap is real: about 1.5 times the throughput on a list inside Rails, and twice on its own. In a real app, database time dominates all of this.

## Development

```sh
bundle install
bundle exec rake test
bundle exec rake bench
bundle exec rake bench:http   # needs wrk
bundle exec rackup examples/config.ru
```

## License

MIT
