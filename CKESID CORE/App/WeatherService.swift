import Foundation
import SwiftUI
import WidgetKit

/// A city the user picked. Only its coordinates are sent, to Open-Meteo, to read the forecast.
struct WeatherPlace: Codable, Equatable, Identifiable, Sendable {
    var name: String
    var area: String
    var latitude: Double
    var longitude: Double
    var id: String { "\(latitude),\(longitude)" }
    var label: String { area.isEmpty ? name : "\(name), \(area)" }
}

struct WeatherHour: Codable, Equatable, Identifiable, Sendable {
    var time: Date
    var temperature: Double
    var code: Int
    var isDay: Bool
    var id: Date { time }
}

struct WeatherReport: Codable, Equatable, Sendable {
    var fetched: Date
    var temperature: Double
    var code: Int
    var isDay: Bool
    var high: Double
    var low: Double
    var hours: [WeatherHour]
}

enum WeatherCode {
    static func title(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Overcast"
        case 45, 48: "Fog"
        case 51, 53, 55, 56, 57: "Drizzle"
        case 61, 63, 66: "Rain"
        case 65, 67: "Heavy rain"
        case 71, 73, 75, 77: "Snow"
        case 80, 81: "Showers"
        case 82: "Heavy showers"
        case 85, 86: "Snow showers"
        case 95: "Thunderstorm"
        case 96, 99: "Thunderstorm, hail"
        default: "—"
        }
    }

    static func symbol(_ code: Int, day: Bool) -> String {
        switch code {
        case 0: day ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: day ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: "cloud.fill"
        case 45, 48: "cloud.fog.fill"
        case 51, 53, 55, 56, 57: "cloud.drizzle.fill"
        case 61, 63, 65, 66, 67, 80, 81, 82: day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case 71, 73, 75, 77, 85, 86: "cloud.snow.fill"
        case 95, 96, 99: "cloud.bolt.rain.fill"
        default: "cloud.sun"
        }
    }
}

@MainActor @Observable
final class WeatherService {
    private static let placeKey = DeskPreferenceKey.make("core-weather-place-v1")
    private static let reportKey = DeskPreferenceKey.make("core-weather-report-v1")
    private static let unitKey = DeskPreferenceKey.make("core-weather-fahrenheit")
    private static let refreshAfter: TimeInterval = 30 * 60

    private(set) var place: WeatherPlace?
    private(set) var report: WeatherReport?
    private(set) var busy = false
    private(set) var message: String?
    private(set) var fahrenheit: Bool
    private(set) var results: [WeatherPlace] = []
    private(set) var searching = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var searchTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        place = defaults.data(forKey: Self.placeKey).flatMap { try? JSONDecoder().decode(WeatherPlace.self, from: $0) }
        report = defaults.data(forKey: Self.reportKey).flatMap { try? JSONDecoder().decode(WeatherReport.self, from: $0) }
        fahrenheit = defaults.object(forKey: Self.unitKey) as? Bool ?? (Locale.current.measurementSystem == .us)
    }

    func degrees(_ celsius: Double) -> String {
        let value = fahrenheit ? celsius * 9 / 5 + 32 : celsius
        return "\(Int(value.rounded()))°"
    }

    var reading: InstrumentReading? {
        guard let place, let report else { return nil }
        return .init(value: degrees(report.temperature), detail: "\(place.name) · \(WeatherCode.title(report.code))",
                     fraction: nil, notes: [WeatherCode.symbol(report.code, day: report.isDay)])
    }

    func setFahrenheit(_ value: Bool) {
        fahrenheit = value
        UserDefaults.standard.set(value, forKey: Self.unitKey)
        WidgetCenter.shared.reloadTimelines(ofKind: "core.weather")
    }

    func choose(_ place: WeatherPlace) {
        self.place = place
        if let data = try? JSONEncoder().encode(place) { UserDefaults.standard.set(data, forKey: Self.placeKey) }
        report = nil
        UserDefaults.standard.removeObject(forKey: Self.reportKey)
        results = []
        refresh(force: true)
    }

    func forget() {
        place = nil; report = nil; message = nil
        UserDefaults.standard.removeObject(forKey: Self.placeKey)
        UserDefaults.standard.removeObject(forKey: Self.reportKey)
        WidgetCenter.shared.reloadTimelines(ofKind: "core.weather")
    }

    func refreshIfNeeded() {
        guard place != nil else { return }
        if let report, Date().timeIntervalSince(report.fetched) < Self.refreshAfter { return }
        refresh()
    }

    func refresh(force: Bool = false) {
        guard let place, task == nil || force else { return }
        task?.cancel()
        busy = true
        task = Task { [weak self] in
            do {
                let report = try await Self.forecast(for: place)
                guard let self, !Task.isCancelled else { return }
                self.report = report
                message = nil
                if let data = try? JSONEncoder().encode(report) { UserDefaults.standard.set(data, forKey: Self.reportKey) }
                WidgetCenter.shared.reloadTimelines(ofKind: "core.weather")
            } catch {
                guard let self, !Task.isCancelled else { return }
                message = "Weather is unavailable right now."
            }
            self?.busy = false
            self?.task = nil
        }
    }

    func search(_ text: String) {
        searchTask?.cancel()
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { results = []; searching = false; return }
        searching = true
        searchTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let found = (try? await Self.places(matching: query)) ?? []
            guard let self, !Task.isCancelled else { return }
            results = found
            searching = false
            if found.isEmpty { message = "No city found for “\(query)”." } else { message = nil }
        }
    }

    // MARK: Open-Meteo

    private struct GeoResponse: Decodable {
        struct Result: Decodable {
            let name: String
            let latitude: Double
            let longitude: Double
            let country: String?
            let admin1: String?
        }
        let results: [Result]?
    }

    private struct ForecastResponse: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let weather_code: Int
            let is_day: Int
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double]
            let temperature_2m_min: [Double]
        }
        struct Hourly: Decodable {
            let time: [Double]
            let temperature_2m: [Double]
            let weather_code: [Int]
            let is_day: [Int]
        }
        let current: Current
        let daily: Daily
        let hourly: Hourly
    }

    nonisolated private static func get(_ components: URLComponents) async throws -> Data {
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("CoreWidgets", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count < 2_000_000 else { throw URLError(.badServerResponse) }
        return data
    }

    nonisolated static func places(matching name: String) async throws -> [WeatherPlace] {
        var components = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        components.queryItems = [.init(name: "name", value: name), .init(name: "count", value: "6"),
                                 .init(name: "language", value: language), .init(name: "format", value: "json")]
        let decoded = try JSONDecoder().decode(GeoResponse.self, from: try await get(components))
        return (decoded.results ?? []).map {
            WeatherPlace(name: $0.name, area: [$0.admin1, $0.country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "),
                         latitude: $0.latitude, longitude: $0.longitude)
        }
    }

    nonisolated static func forecast(for place: WeatherPlace) async throws -> WeatherReport {
        var components = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        components.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", place.latitude)),
            .init(name: "longitude", value: String(format: "%.3f", place.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,is_day"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min"),
            .init(name: "forecast_days", value: "2"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
        ]
        let decoded = try JSONDecoder().decode(ForecastResponse.self, from: try await get(components))
        let now = Date()
        let hourly = decoded.hourly
        let count = min(hourly.time.count, hourly.temperature_2m.count, hourly.weather_code.count, hourly.is_day.count)
        let hours = (0..<count).map {
            WeatherHour(time: Date(timeIntervalSince1970: hourly.time[$0]), temperature: hourly.temperature_2m[$0],
                        code: hourly.weather_code[$0], isDay: hourly.is_day[$0] == 1)
        }.filter { $0.time > now }.prefix(12)
        return WeatherReport(fetched: now, temperature: decoded.current.temperature_2m, code: decoded.current.weather_code,
                             isDay: decoded.current.is_day == 1,
                             high: decoded.daily.temperature_2m_max.first ?? decoded.current.temperature_2m,
                             low: decoded.daily.temperature_2m_min.first ?? decoded.current.temperature_2m,
                             hours: Array(hours))
    }
}

struct WeatherTile: View {
    let weather: WeatherService
    var compact = true
    var dense = false
    @Environment(\.coreFinish) private var finish
    @State private var query = ""
    @State private var choosing = false

    var body: some View {
        Group {
            if let place = weather.place, let report = weather.report, !choosing {
                forecast(place, report)
            } else if weather.place != nil, weather.report == nil, !choosing {
                VStack(spacing: 8) {
                    if weather.busy { ProgressView().controlSize(.small) }
                    Text(weather.message ?? "Reading the forecast…").font(.caption).foregroundStyle(Finish.secondary)
                    Button("Change city") { choosing = true }.buttonStyle(ControlButton(small: true))
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                picker
            }
        }
        .onAppear { weather.refreshIfNeeded() }
    }

    private func forecast(_ place: WeatherPlace, _ report: WeatherReport) -> some View {
        VStack(alignment: .leading, spacing: dense ? 4 : 8) {
            HStack(alignment: .center, spacing: compact ? 8 : 16) {
                Image(systemName: WeatherCode.symbol(report.code, day: report.isDay))
                    .weatherSymbolStyle()
                    .font(.system(size: compact ? (dense ? 26 : 32) : 54))
                VStack(alignment: .leading, spacing: 1) {
                    Text(weather.degrees(report.temperature))
                        .font(.system(size: compact ? (dense ? 22 : 26) : 44, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(WeatherCode.title(report.code)).font(.system(size: compact ? 10 : 14)).foregroundStyle(Finish.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 6) {
                Text(place.name).font(.system(size: compact ? 10 : 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text("H \(weather.degrees(report.high))  L \(weather.degrees(report.low))")
                    .font(.system(size: compact ? 10 : 13)).monospacedDigit().foregroundStyle(Finish.secondary).lineLimit(1)
            }
            if !dense {
                HStack(spacing: 0) {
                    ForEach(report.hours.prefix(compact ? 4 : 8)) { hour in
                        VStack(spacing: 2) {
                            Text(hour.time, format: .dateTime.hour()).font(.system(size: compact ? 8 : 11)).foregroundStyle(Finish.secondary)
                            Image(systemName: WeatherCode.symbol(hour.code, day: hour.isDay)).weatherSymbolStyle()
                                .font(.system(size: compact ? 11 : 16))
                            Text(weather.degrees(hour.temperature)).font(.system(size: compact ? 9 : 12)).monospacedDigit()
                        }.frame(maxWidth: .infinity)
                    }
                }
            }
            if !compact {
                HStack {
                    Button("Change city") { choosing = true }
                    Button("Refresh") { weather.refresh(force: true) }.disabled(weather.busy)
                    Spacer()
                    Picker("Units", selection: Binding(get: { weather.fahrenheit }, set: weather.setFahrenheit)) {
                        Text("°C").tag(false); Text("°F").tag(true)
                    }.pickerStyle(.segmented).fixedSize().labelsHidden()
                }.buttonStyle(ControlButton(small: true))
                Text("Forecast by Open-Meteo.com. Only the city’s coordinates are sent; your location is never read.")
                    .font(.caption2).foregroundStyle(Finish.secondary)
            }
        }
        .contextMenu {
            Button("Change City") { choosing = true }
            Button("Refresh") { weather.refresh(force: true) }
        }
        .accessibilityElement(children: .combine)
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !dense {
                Text("Choose a city").font(.system(size: compact ? 11 : 15, weight: .semibold))
            }
            HStack(spacing: 4) {
                TextField("City", text: $query)
                    .textFieldStyle(.roundedBorder).controlSize(.small)
                    .onChange(of: query) { _, text in weather.search(text) }
                    .accessibilityIdentifier("weather-city")
                if weather.place != nil {
                    Button { choosing = false; query = "" } label: { Image(systemName: "xmark") }
                        .buttonStyle(ControlButton(small: true)).accessibilityLabel("Cancel")
                }
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(weather.results) { place in
                        Button {
                            weather.choose(place); choosing = false; query = ""
                        } label: {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(place.name).font(.system(size: 11, weight: .medium))
                                if !place.area.isEmpty { Text(place.area).font(.system(size: 9)).foregroundStyle(Finish.secondary) }
                            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain).padding(.vertical, 2)
                    }
                    if weather.results.isEmpty {
                        Text(weather.searching ? "Searching…" : query.count < 2 ? "No location access needed." : weather.message ?? "")
                            .font(.system(size: 10)).foregroundStyle(Finish.secondary)
                    }
                }
            }
        }
    }
}

private struct WeatherSymbolStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        // Multicolor clouds are white and vanish on a light panel; give them a soft outline there.
        if scheme == .dark { content.symbolRenderingMode(.multicolor) }
        else { content.symbolRenderingMode(.multicolor).shadow(color: .black.opacity(0.35), radius: 0.8) }
    }
}

extension View {
    func weatherSymbolStyle() -> some View { modifier(WeatherSymbolStyle()) }
}
