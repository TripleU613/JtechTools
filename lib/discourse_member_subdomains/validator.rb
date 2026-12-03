# frozen_string_literal: true

require "ipaddr"

module ::DiscourseMemberSubdomains
  module Validator
    ALLOWED_TYPES = %w[A AAAA CNAME].freeze
    LABEL_REGEX = /\A[a-z0-9](?:[a-z0-9-]{1,30}[a-z0-9])\z/
    FQDN_LABEL_REGEX = /\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/

    # RFC 1918, loopback, CGNAT, link-local, multicast, documentation, reserved
    BLOCKED_IPV4_RANGES = [
      IPAddr.new("0.0.0.0/8"),
      IPAddr.new("10.0.0.0/8"),
      IPAddr.new("100.64.0.0/10"),
      IPAddr.new("127.0.0.0/8"),
      IPAddr.new("169.254.0.0/16"),
      IPAddr.new("172.16.0.0/12"),
      IPAddr.new("192.0.0.0/24"),
      IPAddr.new("192.0.2.0/24"),
      IPAddr.new("192.168.0.0/16"),
      IPAddr.new("198.18.0.0/15"),
      IPAddr.new("198.51.100.0/24"),
      IPAddr.new("203.0.113.0/24"),
      IPAddr.new("224.0.0.0/4"),
      IPAddr.new("240.0.0.0/4"),
    ].freeze

    BLOCKED_IPV6_RANGES = [
      IPAddr.new("::/128"),
      IPAddr.new("::1/128"),
      IPAddr.new("100::/64"),
      IPAddr.new("2001:db8::/32"),
      IPAddr.new("fc00::/7"),
      IPAddr.new("fe80::/10"),
      IPAddr.new("ff00::/8"),
    ].freeze

    BLOCKED_CNAME_SUFFIXES = %w[localhost local internal home.arpa invalid test example].freeze

    def self.normalize_label(raw)
      raw.to_s.strip.downcase
    end

    def self.normalize_type(raw)
      raw.to_s.strip.upcase
    end

    def self.normalize_target(record_type, raw)
      value = raw.to_s.strip
      record_type == "CNAME" ? value.downcase.sub(/\.+\z/, "") : value
    end

    def self.validate_label!(label)
      unless label.match?(LABEL_REGEX)
        raise ValidationError,
              "Subdomain must be 3 to 32 lowercase letters, numbers, or hyphens, and cannot start or end with a hyphen."
      end

      raise ValidationError, "Subdomain cannot contain consecutive hyphens." if label.include?("--")

      if DiscourseMemberSubdomains.reserved_names.include?(label)
        raise ValidationError, "That subdomain name is reserved."
      end

      label
    end

    def self.validate_type!(record_type)
      if ALLOWED_TYPES.exclude?(record_type)
        raise ValidationError, "Record type must be A, AAAA, or CNAME."
      end

      record_type
    end

    def self.validate_target!(record_type, target)
      if target.empty? || target.length > 253
        raise ValidationError, "Target cannot be empty or longer than 253 characters."
      end

      case record_type
      when "A"
        validate_ipv4!(target)
      when "AAAA"
        validate_ipv6!(target)
      when "CNAME"
        validate_cname!(target)
      else
        raise ValidationError, "Record type must be A, AAAA, or CNAME."
      end
    end

    def self.validate_ipv4!(target)
      ip = IPAddr.new(target)
      raise ValidationError, "Target must be a valid IPv4 address." unless ip.ipv4?

      if BLOCKED_IPV4_RANGES.any? { |range| range.include?(ip) }
        raise ValidationError, "Private, loopback, or reserved IPv4 addresses are not allowed."
      end

      ip.to_s
    rescue IPAddr::InvalidAddressError
      raise ValidationError, "Target must be a valid IPv4 address."
    end

    def self.validate_ipv6!(target)
      ip = IPAddr.new(target)
      raise ValidationError, "Target must be a valid IPv6 address." unless ip.ipv6?

      if ip.ipv4_mapped?
        validate_ipv4!(ip.native.to_s)
        raise ValidationError, "IPv4-mapped IPv6 addresses are not allowed."
      end

      if BLOCKED_IPV6_RANGES.any? { |range| range.include?(ip) }
        raise ValidationError, "Private, loopback, or reserved IPv6 addresses are not allowed."
      end

      ip.to_s
    rescue IPAddr::InvalidAddressError
      raise ValidationError, "Target must be a valid IPv6 address."
    end

    def self.validate_cname!(target)
      labels = target.split(".")
      if labels.length < 2 || labels.any? { |l| !l.match?(FQDN_LABEL_REGEX) }
        raise ValidationError,
              "CNAME target must be a valid domain name (for example, user.github.io)."
      end

      if labels.last.match?(/\A\d+\z/)
        raise ValidationError, "CNAME target must be a domain name, not an IP address."
      end

      blocked =
        BLOCKED_CNAME_SUFFIXES + [Discourse.current_hostname.to_s.downcase] +
          DiscourseMemberSubdomains.domains.map(&:name) + DiscourseMemberSubdomains.blocked_targets

      blocked
        .reject(&:empty?)
        .each do |suffix|
          clean = suffix.sub(/\A\.+/, "").sub(/\.+\z/, "")
          if target == clean || target.end_with?(".#{clean}")
            raise ValidationError, "CNAME target #{target} is not allowed."
          end
        end

      target
    end
  end
end
