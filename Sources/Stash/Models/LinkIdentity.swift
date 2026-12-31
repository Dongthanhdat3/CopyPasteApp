import CoreLocation
import Foundation

struct LinkIdentity {
  let url: URL
  let host: String
  let title: String
  let detail: String
  let map: Bool
  let coordinate: CLLocationCoordinate2D?
  let placeID: String?
  let place: String?
  let video: Bool
  let tag: String

  init?(_ address: String) {
    guard let url = Self.address(address),
      let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
      let domain = url.host?.lowercased(), !domain.isEmpty
    else { return nil }
    self.url = url
    let h = domain.hasPrefix("www.") ? String(domain.dropFirst(4)) : domain
    host = h
    let path = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
    let google =
      h == "google.com" || h == "google.com.vn" || h == "google.co.uk" || h == "google.de"
      || h == "google.fr"
    let isMap =
      [
        "maps.apple", "maps.apple.com", "maps.google.com", "maps.google.com.vn", "maps.app.goo.gl",
        "maps.google.co.uk", "openstreetmap.org", "mapy.com", "waze.com",
      ].contains(h) || (google && path.first == "maps") || (h == "goo.gl" && path.first == "maps")
    map = isMap
    video = [
      "youtu.be", "youtube.com", "m.youtube.com", "youtube-nocookie.com", "vimeo.com",
      "player.vimeo.com", "tiktok.com", "vm.tiktok.com", "vt.tiktok.com", "twitch.tv",
    ].contains(h)
    let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func value(_ names: [String]) -> String? {
      for name in names {
        if let result = params.first(where: { $0.name.lowercased() == name })?.value?
          .replacingOccurrences(of: "+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines),
          !result.isEmpty
        {
          return String(result.prefix(180))
        }
      }
      return nil
    }
    let id = value(["place-id", "destination-place-id", "auid", "placeid"])
    placeID = isMap ? id : nil
    let q = value([
      "name", "destination", "daddr", "q", "query", "address", "search", "title", "text",
    ])
    let entry = path.firstIndex(where: { $0 == "place" || $0 == "search" }).flatMap {
      path.indices.contains($0 + 1) ? path[$0 + 1].replacingOccurrences(of: "+", with: " ") : nil
    }
    var location: CLLocationCoordinate2D?
    if isMap {
      let viewport = path.first(where: { $0.hasPrefix("@") }).map { String($0.dropFirst()) }
      // Google place links can center the viewport away from the actual pin.
      let pin: String? = {
        guard google || h.hasPrefix("maps.google.") else { return nil }
        guard
          let range = url.path.range(
            of: #"!3d-?\d{1,2}(?:\.\d+)?!4d-?\d{1,3}(?:\.\d+)?"#, options: .regularExpression)
        else { return nil }
        return String(url.path[range].dropFirst(3)).replacingOccurrences(of: "!4d", with: ",")
      }()
      let osmPin: String? = {
        guard h == "openstreetmap.org" else { return nil }
        if let lat = value(["mlat"]), let lon = value(["mlon"]) { return lat + "," + lon }
        guard let fragment = url.fragment, fragment.hasPrefix("map=") else { return nil }
        let components = fragment.split(separator: "/")
        return components.count == 3 ? String(components[1]) + "," + components[2] : nil
      }()
      for pair in [
        pin, osmPin,
        value(["coordinate", "ll", "destination", "daddr"]), q, viewport, value(["center", "sll"]),
      ].compactMap({ $0 }) {
        let parts = pair.components(separatedBy: ",")
        if parts.count >= 2, let lat = Double(parts[0].trimmingCharacters(in: .whitespaces)),
          let lng = Double(parts[1].trimmingCharacters(in: .whitespaces))
        {
          let center = CLLocationCoordinate2D(latitude: lat, longitude: lng)
          if lat.isFinite, lng.isFinite, CLLocationCoordinate2DIsValid(center) {
            location = center
            break
          }
        }
      }
    }
    coordinate = location
    place = isMap ? entry ?? q : nil
    var bits = path.suffix(4).map { s -> String in
      var part = s
      if ["html", "htm", "php", "asp", "aspx"].contains((s as NSString).pathExtension.lowercased())
      {
        part = (s as NSString).deletingPathExtension
      }
      return String(part.prefix(180))
    }
    let last = bits.last ?? ""
    let number = !last.isEmpty && last.allSatisfy(\.isNumber)
    if number { bits.removeLast() }
    let slug = bits.last ?? ""
    let normalized = slug.components(separatedBy: CharacterSet(charactersIn: "-+_")).filter {
      !$0.isEmpty
    }
    let heading = normalized.map { word in
      word == word.lowercased() ? word.prefix(1).uppercased() + word.dropFirst() : word
    }.joined(separator: " ")
    let key = value(["v", "id", "p", "article", "page", "doc", "item"]) ?? (number ? last : "")
    let code = address.utf8.reduce(UInt32(71)) { ($0 &* 31) &+ UInt32($1) }
    tag = String(format: "%04X", code & 0xffff)
    if isMap {
      if let text = entry ?? q {
        title = text
      } else if let location {
        title = String(format: "%.6f, %.6f", location.latitude, location.longitude)
      } else if h == "maps.apple" && path.first == "p" && last.count > 4 {
        title = "Địa điểm · " + String(last.suffix(5))
      } else {
        title = h.hasPrefix("maps.apple") ? "Apple Maps" : "Bản đồ"
      }
    } else if let q,
      slug.isEmpty || ["search", "results", "find", "index", "s"].contains(slug.lowercased())
    {
      title = q
    } else if !heading.isEmpty {
      title = heading
    } else {
      title = q ?? (key.isEmpty ? h : key)
    }
    if isMap, let location {
      detail = String(format: "%.6f, %.6f", location.latitude, location.longitude)
    } else if isMap, let value = id ?? (last == "place" ? nil : last), !value.isEmpty {
      detail = h + "  ·  " + String(value.suffix(11))
    } else if !key.isEmpty && key != title && key.count < 48 {
      detail = h + "  ·  " + key
    } else if !path.isEmpty && params.allSatisfy({ $0.name.lowercased().hasPrefix("utm_") })
      && url.fragment == nil
    {
      detail = h + "/" + path.suffix(2).joined(separator: "/")
    } else if params.isEmpty && url.fragment == nil {
      detail = h
    } else {
      detail = h + "  ·  " + tag
    }
  }
  var permitsLoading: Bool {
    guard !personal, url.user == nil, url.password == nil,
      url.port == nil || url.port == 443 || url.port == 80,
      host == url.host?.lowercased() || "www." + host == url.host?.lowercased(),
      !host.hasSuffix("."), !["my-location", "parked-car"].contains(placeID ?? ""),
      host.contains("."), !host.contains(":"), !host.hasSuffix(".local"),
      !host.hasSuffix(".localhost"), !host.hasSuffix(".internal"),
      !host.allSatisfy({ $0.isNumber || $0 == "." }),
      host.split(separator: ".").last?.contains(where: { $0.isLetter }) == true,
      !host.hasSuffix(".lan"), !host.hasSuffix(".home.arpa"), !host.hasSuffix(".corp"),
      !host.hasPrefix("accounts."), !host.hasPrefix("auth."), !host.hasPrefix("login.")
    else { return false }
    let blocked = [
      "state", "api_key", "apikey", "secret", "ticket", "jwt", "authuser", "access_key",
      "x-goog-signature",
      "password", "token", "access_token", "key", "code", "signature", "auth", "session",
      "x-amz-signature", "accesskey", "authkey", "auth_token", "refresh_token", "id_token",
      "client_secret", "pass", "pwd", "otp", "sessionid", "session_id", "sid", "sig", "sso",
      "x-amz-credential", "x-goog-credential", "resourcekey", "confirmation_code", "magic_link",
    ]
    let names =
      URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map {
        $0.name.lowercased()
      } ?? []
    let segments = url.pathComponents.map { $0.lowercased() }
    if let fragment = url.fragment?.removingPercentEncoding?.lowercased(),
      blocked.contains(where: { fragment.contains($0 + "=") })
    {
      return false
    }
    return !names.contains(where: blocked.contains)
      && !segments.contains(where: {
        [
          "login", "logout", "signin", "reset", "unsubscribe", "verify", "oauth", "authorize",
          "reset-password", "password-reset", "forgot-password", "sign-in", "sign-out",
          "magic-link", "magic_login",
          "activate", "activation", "checkout", "auth", "password", "2fa", "invite", "invitations",
          "confirm", "sso",
        ]
        .contains($0)
      })
  }
}
