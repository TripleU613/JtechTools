# frozen_string_literal: true

require "net/http"
require "json"

module ::DiscourseMemberSubdomains
  module Providers
    class Cloudflare
      API_BASE = "https://api.cloudflare.com/client/v4"
      TIMEOUT = 15

      def initialize(api_token:)
        @api_token = api_token.to_s.strip
      end

      # Always creates or updates a DNS-only (proxied: false) record.
      def upsert(domain_config, label:, record_type:, target:, existing_id: nil)
        raise ProviderError, "Cloudflare API token is not configured." if @api_token.empty?
        if domain_config.zone_id.blank?
          raise ProviderError, "Cloudflare zone ID is missing for #{domain_config.name}."
        end

        fqdn = "#{label}.#{domain_config.name}"
        payload = {
          type: record_type,
          name: fqdn,
          content: target,
          ttl: 1,
          proxied: false,
          comment: "Managed by Discourse member subdomains",
        }

        zone_id = URI.encode_www_form_component(domain_config.zone_id)

        if existing_id.present?
          rec_id = URI.encode_www_form_component(existing_id)
          data = request(:put, "/zones/#{zone_id}/dns_records/#{rec_id}", payload)
          data.dig("result", "id") || existing_id
        else
          data = request(:post, "/zones/#{zone_id}/dns_records", payload)
          id = data.dig("result", "id")
          raise ProviderError, "Cloudflare did not return a record ID for #{fqdn}." if id.blank?
          id
        end
      end

      def delete(domain_config, record_id:, label:, record_type:)
        raise ProviderError, "Cloudflare API token is not configured." if @api_token.empty?
        return if domain_config.zone_id.blank? || record_id.blank?

        zone_id = URI.encode_www_form_component(domain_config.zone_id)
        rec_id = URI.encode_www_form_component(record_id)
        request(:delete, "/zones/#{zone_id}/dns_records/#{rec_id}", nil, allow_not_found: true)
      end

      private

      def request(method, path, body, allow_not_found: false)
        uri = URI("#{API_BASE}#{path}")
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = true
        http.open_timeout = TIMEOUT
        http.read_timeout = TIMEOUT

        req_class =
          case method
          when :post
            Net::HTTP::Post
          when :put
            Net::HTTP::Put
          when :delete
            Net::HTTP::Delete
          else
            Net::HTTP::Get
          end

        req = req_class.new(uri.request_uri)
        req["Authorization"] = "Bearer #{@api_token}"
        req["Content-Type"] = "application/json"
        req.body = JSON.generate(body) if body

        response = http.request(req)
        code = response.code.to_i
        return {} if allow_not_found && code == 404

        parsed = JSON.parse(response.body.to_s)
        unless code.between?(200, 299) && parsed["success"]
          message =
            Array(parsed["errors"]).map { |e| e["message"] }.compact.join("; ").presence ||
              "HTTP #{code}"
          raise ProviderError, "Cloudflare DNS error: #{message}"
        end

        parsed
      rescue JSON::ParserError
        raise ProviderError, "Cloudflare returned an invalid response."
      rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError => e
        raise ProviderError, "Could not reach Cloudflare: #{e.message}"
      end
    end
  end
end
