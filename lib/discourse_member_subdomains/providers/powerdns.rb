# frozen_string_literal: true

require "net/http"
require "json"

module ::DiscourseMemberSubdomains
  module Providers
    # Self-hosted PowerDNS HTTP API v1 provider for unlimited DNS records.
    class Powerdns
      TIMEOUT = 15

      def initialize(base_url:, api_key:)
        @base_url = base_url.to_s.strip.sub(%r{/+\z}, "")
        @api_key = api_key.to_s.strip
      end

      def upsert(domain_config, label:, record_type:, target:, existing_id: nil)
        ensure_configured!
        zone = canonical(domain_config.name)
        name = canonical("#{label}.#{domain_config.name}")
        content = record_type == "CNAME" ? canonical(target) : target

        rrsets = []
        if existing_id.present? && existing_id != "#{record_type}:#{name}"
          old_type, old_name = existing_id.split(":", 2)
          if old_type.present? && old_name.present?
            rrsets << { name: old_name, type: old_type, changetype: "DELETE" }
          end
        end

        rrsets << {
          name: name,
          type: record_type,
          ttl: 300,
          changetype: "REPLACE",
          records: [{ content: content, disabled: false }],
        }

        patch_zone(zone, rrsets)
        "#{record_type}:#{name}"
      end

      def delete(domain_config, record_id:, label:, record_type:)
        ensure_configured!
        zone = canonical(domain_config.name)
        if record_id.present? && record_id.include?(":")
          type, name = record_id.split(":", 2)
        else
          type = record_type
          name = canonical("#{label}.#{domain_config.name}")
        end

        patch_zone(zone, [{ name: name, type: type, changetype: "DELETE" }], allow_not_found: true)
      end

      private

      def ensure_configured!
        if @base_url.empty? || @api_key.empty?
          raise ProviderError, "PowerDNS API URL and key must be configured."
        end
      end

      def canonical(host)
        host.end_with?(".") ? host : "#{host}."
      end

      def patch_zone(zone, rrsets, allow_not_found: false)
        uri = URI("#{@base_url}/zones/#{zone}")
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = TIMEOUT
        http.read_timeout = TIMEOUT

        req = Net::HTTP::Patch.new(uri.request_uri)
        req["X-API-Key"] = @api_key
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(rrsets: rrsets)

        response = http.request(req)
        code = response.code.to_i
        return if allow_not_found && code == 404
        return if code.between?(200, 299)

        raise ProviderError, "PowerDNS error (HTTP #{code}): #{response.body.to_s.truncate(200)}"
      rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError => e
        raise ProviderError, "Could not reach PowerDNS: #{e.message}"
      end
    end
  end
end
