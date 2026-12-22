module RadiantMembershipManager
  # The reader extension's shared page parts (its navigation, greeting and
  # notices), drawn in this engine's pages, link to the reader's own pages
  # by name. This finds those names in the reader's routes.
  module ReaderLinksHelper
    private

    def method_missing(name, ...)
      reader_link?(name) ? radiant_reader.public_send(name, ...) : super
    end

    def respond_to_missing?(name, include_private = false) = reader_link?(name) || super

    def reader_link?(name)
      name.end_with?("_url", "_path") && RadiantReader::Engine.routes.url_helpers.method_defined?(name)
    end
  end
end
