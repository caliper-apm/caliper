# frozen_string_literal: true

require "minitest/autorun"
require "socket"
require "tempfile"
require "zlib"
require "stringio"
require "digest"
require_relative "../lib/fastlane/plugin/caliper_apm/actions/caliper_upload_symbols_action"

class CaliperFastlaneUploaderTest < Minitest::Test
  def test_register_and_gzip_symbol_upload
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    received = []

    thread = Thread.new do
      2.times do
        client = server.accept
        request_line = client.gets
        headers = {}
        while (line = client.gets) && line != "\r\n"
          k, v = line.split(":", 2)
          headers[k.downcase.strip] = v.strip if k && v
        end
        body = client.read(headers["content-length"].to_i)
        received << { line: request_line.strip, headers: headers, body: body }

        resp_body = request_line.include?("/v1/symbols/upload") ? '{"symbol_id":"sym-ios-1"}' : '{"status":"registered"}'
        status = request_line.include?("/v1/symbols/upload") ? "201 Created" : "200 OK"
        client.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\nContent-Length: #{resp_body.bytesize}\r\nConnection: close\r\n\r\n#{resp_body}")
        client.close
      end
    end

    tmp = Tempfile.new(["atlas", ".dsym.json"])
    payload_str = '{"entries":[{"address":"0x1040","symbol":"ImageDecoder.decodeFrame(_:)","file":"ImageDecoder.swift","line":84}]}'
    tmp.write(payload_str)
    tmp.flush

    receipt = Fastlane::Actions::CaliperUploadSymbolsAction.run(
      server_url: "http://127.0.0.1:#{port}",
      api_key: "ios-ci-key",
      app_id: "dev.caliper.demo",
      platform: "ios",
      env: "prod",
      app_version: "1.1.0",
      build_number: "110",
      git_sha: "1100002abcdef",
      kind: "dsym",
      symbol_path: tmp.path,
      binary_size_bytes: 34_812_416,
      binary_artifact_kind: "ipa"
    )

    thread.join(5)
    server.close
    tmp.close!

    assert_equal 2, received.length
    assert_includes received[0][:line], "POST /v1/releases/register"
    assert_equal "ios-ci-key", received[0][:headers]["x-caliper-key"]
    reg_json = JSON.parse(received[0][:body])
    assert_equal 34_812_416, reg_json["binary_size_bytes"]
    assert_equal "ipa", reg_json["binary_artifact_kind"]

    assert_includes received[1][:line], "POST /v1/symbols/upload"
    assert_equal "gzip", received[1][:headers]["content-encoding"]
    decompressed = Zlib::GzipReader.new(StringIO.new(received[1][:body])).read
    assert_equal payload_str, decompressed
    assert_equal Digest::SHA256.hexdigest(payload_str), received[1][:headers]["x-caliper-sha256"]
    assert_equal 201, receipt[:status]
    assert_equal "sym-ios-1", receipt[:body]["symbol_id"]
  end

  def test_flutter_dwarf_directory_batch_upload
    require "tmpdir"
    server = TCPServer.new("127.0.0.1", 0)
    port = server.addr[1]
    received = []

    thread = Thread.new do
      3.times do
        client = server.accept
        request_line = client.gets
        headers = {}
        while (line = client.gets) && line != "\r\n"
          k, v = line.split(":", 2)
          headers[k.downcase.strip] = v.strip if k && v
        end
        body = client.read(headers["content-length"].to_i)
        received << { line: request_line.strip, headers: headers, body: body }

        resp_body = request_line.include?("/v1/symbols/upload") ? '{"symbol_id":"sym-flt"}' : '{"status":"registered"}'
        status = request_line.include?("/v1/symbols/upload") ? "201 Created" : "200 OK"
        client.write("HTTP/1.1 #{status}\r\nContent-Type: application/json\r\nContent-Length: #{resp_body.bytesize}\r\nConnection: close\r\n\r\n#{resp_body}")
        client.close
      end
    end

    receipts = nil
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "app.ios-arm64.symbols"), "mock-ios-arm64-dwarf")
      File.binwrite(File.join(dir, "app.ios-x64.symbols"), "mock-ios-x64-dwarf")
      receipts = Fastlane::Actions::CaliperUploadSymbolsAction.run(
        server_url: "http://127.0.0.1:#{port}",
        api_key: "flt-key",
        app_id: "dev.caliper.flutter",
        platform: "ios",
        env: "prod",
        app_version: "2.0.0",
        build_number: "200",
        kind: "flutter_dwarf",
        symbol_path: dir
      )
    end

    thread.join(5)
    server.close

    assert_equal 3, received.length
    reg_json = JSON.parse(received[0][:body])
    assert_equal "flutter", reg_json["adapter"]
    assert_includes received[1][:line], "kind=flutter_dwarf"
    assert_includes received[2][:line], "kind=flutter_dwarf"
    assert_equal 2, receipts.length
  end
end
