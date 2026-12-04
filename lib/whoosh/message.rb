module Whoosh
  # An English message that also names itself, so config.translate can put it in the client's language.
  # It is a String, so code and tests that compare messages keep working.
  class Message < String
    attr_reader :key, :vars

    def initialize(english, key, **vars)
      super(english)
      @key = key
      @vars = vars
    end
  end
end
