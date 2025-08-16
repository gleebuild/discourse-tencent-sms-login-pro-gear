# frozen_string_literal: true

require "net/http"
require "uri"
require "json"
require "openssl"
require "digest"

class TencentSmsClient
  ENDPOINT = "https://sms.tencentcloudapi.com".freeze
  API_VERSION = "2021-01-11".freeze

  def initialize(secret_id:, secret_key:, region:, sdk_app_id:, sign_name:, template_id:)
    @secret_id  = secret_id
    @secret_key = secret_key
    @region     = region || "ap-guangzhou"
    @sdk_app_id = sdk_app_id
    @sign_name  = sign_name
    @template_id = template_id
  end

  # phone: E.164 string like +8613800000000, or plain "13800000000" (will be normalized to +86)
  # code: the 6-digit code to inject into your template's first variable
  # Returns [ok, error_message, raw_response]
  def send(phone, code)
    return [false, "missing credentials", nil] if @secret_id.to_s.empty? || @secret_key.to_s.empty?

    e164 = normalize_phone(phone)
    body = {
      "SmsSdkAppId"    => @sdk_app_id,
      "SignName"       => @sign_name,
      "TemplateId"     => @template_id,
      "TemplateParamSet"=> [code],
      "PhoneNumberSet" => [e164]
    }

    timestamp = Time.now.to_i
    headers = tc3_headers("sms", "SendSms", timestamp, body)

    uri = URI.parse(ENDPOINT)
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = true
    req = Net::HTTP::Post.new(uri.request_uri)
    headers.each { |k, v| req[k] = v }
    req.body = JSON.dump(body)

    resp = http.request(req)
    json = JSON.parse(resp.body) rescue { "error" => "invalid json", "body" => resp.body }

    status = json.dig("Response", "SendStatusSet", 0, "Code")
    if status == "Ok"
      [true, nil, json]
    else
      msg = json.dig("Response", "Error", "Message") ||
            json.dig("Response", "SendStatusSet", 0, "Message") ||
            "unknown_error"
      [false, msg, json]
    end
  rescue => e
    [false, e.message, nil]
  end

  private

  def normalize_phone(phone)
    p = phone.to_s.strip
    return p if p.start_with?("+")
    # Default to +86 if not provided
    "+86#{p}"
  end

  def tc3_headers(service, action, timestamp, body_hash)
    host = URI.parse(ENDPOINT).host
    content_type = "application/json; charset=utf-8"
    canonical_uri = "/"
    canonical_querystring = ""
    canonical_headers = "content-type:#{content_type}\nhost:#{host}\n"
    signed_headers = "content-type;host"
    payload = JSON.dump(body_hash)
    hashed_request_payload = Digest::SHA256.hexdigest(payload)
    canonical_request = [
      "POST",
      canonical_uri,
      canonical_querystring,
      canonical_headers,
      signed_headers,
      hashed_request_payload
    ].join("\n")

    date = Time.at(timestamp).utc.strftime("%Y-%m-%d")
    credential_scope = "#{date}/#{service}/tc3_request"
    string_to_sign = [
      "TC3-HMAC-SHA256",
      timestamp.to_s,
      credential_scope,
      Digest::SHA256.hexdigest(canonical_request)
    ].join("\n")

    secret_date = OpenSSL::HMAC.digest("sha256", "TC3" + @secret_key, date)
    secret_service = OpenSSL::HMAC.digest("sha256", secret_date, service)
    secret_signing = OpenSSL::HMAC.digest("sha256", secret_service, "tc3_request")
    signature_bin = OpenSSL::HMAC.digest("sha256", secret_signing, string_to_sign)
    signature = signature_bin.unpack1("H*")

    authorization = [
      "TC3-HMAC-SHA256 Credential=#{@secret_id}/#{credential_scope}",
      "SignedHeaders=#{signed_headers}",
      "Signature=#{signature}"
    ].join(", ")

    {
      "Content-Type"   => content_type,
      "Host"           => host,
      "X-TC-Action"    => action,
      "X-TC-Version"   => API_VERSION,
      "X-TC-Timestamp" => timestamp.to_s,
      "X-TC-Region"    => @region,
      "Authorization"  => authorization
    }
  end
end
