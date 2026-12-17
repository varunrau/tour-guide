import CoreLocation
import SwiftUI

/// The forecast where a tour is, from Open-Meteo, which needs no account. It's only sent the tour's location.
nonisolated struct Forecast: Decodable, Sendable {
    struct Now: Decodable, Sendable {
        let time: Double
        let temperature2m: Double
        let weatherCode: Int
        let isDay: Int
        enum CodingKeys: String, CodingKey { case time, temperature2m = "temperature_2m", weatherCode = "weather_code", isDay = "is_day" }
    }
    struct Hours: Decodable, Sendable {
        let time: [Double]
        let temperature2m: [Double]
        let weatherCode: [Int]
        let precipitationProbability: [Int?]
        let isDay: [Int]
        enum CodingKeys: String, CodingKey {
            case time, temperature2m = "temperature_2m", weatherCode = "weather_code", isDay = "is_day", precipitationProbability = "precipitation_probability"
        }
    }
    struct Days: Decodable, Sendable {
        let time: [Double]
        let weatherCode: [Int]
        let temperature2mMax: [Double]
        let temperature2mMin: [Double]
        let precipitationProbabilityMax: [Int?]
        enum CodingKeys: String, CodingKey {
            case time, weatherCode = "weather_code", temperature2mMax = "temperature_2m_max", temperature2mMin = "temperature_2m_min"
            case precipitationProbabilityMax = "precipitation_probability_max"
        }
    }
    let timezone: String
    let current: Now
    let hourly: Hours
    let daily: Days

    var timeZone: TimeZone { TimeZone(identifier: timezone) ?? .current }

    static func load(at place: CLLocationCoordinate2D) async throws -> Forecast {
        var url = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        url.queryItems = [
            .init(name: "latitude", value: String(format: "%.3f", place.latitude)),
            .init(name: "longitude", value: String(format: "%.3f", place.longitude)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "timezone", value: "auto"), .init(name: "timeformat", value: "unixtime"),
            .init(name: "forecast_days", value: "7"),
        ]
        let (data, response) = try await URLSession(configuration: .ephemeral).data(from: url.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(Forecast.self, from: data)
    }
}

/// What a WMO weather code looks like and is called.
nonisolated struct Conditions {
    let symbol: String
    let name: String

    init(code: Int, isDay: Bool = true) {
        (symbol, name) = switch code {
        case 0: (isDay ? "sun.max.fill" : "moon.stars.fill", "Clear")
        case 1: (isDay ? "sun.max.fill" : "moon.fill", "Mostly clear")
        case 2: (isDay ? "cloud.sun.fill" : "cloud.moon.fill", "Partly cloudy")
        case 3: ("cloud.fill", "Cloudy")
        case 45, 48: ("cloud.fog.fill", "Fog")
        case 51, 53, 55: ("cloud.drizzle.fill", "Drizzle")
        case 56, 57, 66, 67: ("cloud.sleet.fill", "Freezing rain")
        case 61, 63: ("cloud.rain.fill", "Rain")
        case 65: ("cloud.heavyrain.fill", "Heavy rain")
        case 80, 81: (isDay ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill", "Showers")
        case 82: ("cloud.heavyrain.fill", "Heavy showers")
        case 71, 73, 77, 85: ("cloud.snow.fill", "Snow")
        case 75, 86: ("snowflake", "Heavy snow")
        case 95, 96, 99: ("cloud.bolt.rain.fill", "Thunderstorms")
        default: ("cloud.fill", "Cloudy")
        }
    }
}

/// Weather symbols in colour, with grey clouds: Apple's own colours draw them white, which vanishes on a light page.
struct WeatherSymbol: View {
    let conditions: Conditions

    var body: some View {
        let name = conditions.symbol
        let wet: Color = .cyan, sun: Color = .yellow
        if !name.contains("cloud") {
            Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(name.contains("sun") ? sun : name == "snowflake" ? wet : .secondary, .secondary)
        } else if name.contains("sun.rain") || name.contains("moon.rain") {
            Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(.secondary, name.contains("sun") ? sun : .secondary, wet)
        } else if name.contains("bolt") {
            Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(.secondary, sun, wet)
        } else {
            let second: Color = name.contains("sun") ? sun : name.contains("moon") || name.contains("fog") || name == "cloud.fill" ? .gray : wet
            Image(systemName: name).symbolRenderingMode(.palette).foregroundStyle(.secondary, second)
        }
    }
}

/// Whole degrees in the visitor's own units, from Celsius.
func degrees(_ celsius: Double) -> String {
    Measurement(value: celsius, unit: UnitTemperature.celsius)
        .formatted(.measurement(width: .narrow, usage: .weather, numberFormatStyle: .number.precision(.fractionLength(0))))
}

/// A line on the tour page with the weather there now. Tapping it opens the week's forecast.
struct WeatherButton: View {
    let place: String
    let forecast: Forecast
    @State private var showing = false

    var body: some View {
        let now = Conditions(code: forecast.current.weatherCode, isDay: forecast.current.isDay == 1)
        let today = forecast.daily.temperature2mMax.isEmpty ? "" : " · H \(degrees(forecast.daily.temperature2mMax[0])) L \(degrees(forecast.daily.temperature2mMin[0]))"
        Button { showing = true } label: {
            HStack(spacing: 10) {
                WeatherSymbol(conditions: now).font(.title3).frame(width: 30)
                Text(degrees(forecast.current.temperature2m)).font(.headline).monospacedDigit()
                Text(now.name + today).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(.fill.quaternary, in: .rect(cornerRadius: 18))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Weather in \(place): \(degrees(forecast.current.temperature2m)), \(now.name)")
        .accessibilityHint("Shows the forecast for the week")
        .sheet(isPresented: $showing) { ForecastView(place: place, forecast: forecast) }
    }
}

/// The next day hour by hour, then the week.
struct ForecastView: View {
    @Environment(\.dismiss) private var dismiss
    let place: String
    let forecast: Forecast

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    now
                    hours
                    days
                    Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!)
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("Weather in \(place)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }

    private var now: some View {
        let c = Conditions(code: forecast.current.weatherCode, isDay: forecast.current.isDay == 1)
        return VStack(spacing: 6) {
            WeatherSymbol(conditions: c).font(.system(size: 52))
            Text(degrees(forecast.current.temperature2m)).font(.system(size: 56, weight: .light)).monospacedDigit()
            Text(c.name).font(.title3)
            if !forecast.daily.time.isEmpty {
                Text("H \(degrees(forecast.daily.temperature2mMax[0]))  L \(degrees(forecast.daily.temperature2mMin[0]))").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    /// From this hour, for a day.
    private var hours: some View {
        let h = forecast.hourly
        let start = h.time.firstIndex { $0 + 3600 > forecast.current.time } ?? 0
        return ScrollView(.horizontal) {
            HStack(spacing: 22) {
                ForEach(start..<min(start + 24, h.time.count), id: \.self) { i in
                    let c = Conditions(code: h.weatherCode[i], isDay: h.isDay[i] == 1)
                    VStack(spacing: 8) {
                        Text(i == start ? "Now" : local(h.time[i], .dateTime.hour()))
                            .font(.subheadline.weight(.medium))
                        WeatherSymbol(conditions: c).font(.title3).frame(height: 26)
                            .accessibilityLabel(c.name)
                        Text(chance(h.precipitationProbability[i])).font(.caption2.weight(.semibold)).foregroundStyle(.cyan)
                        Text(degrees(h.temperature2m[i])).font(.headline).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .background(.fill.quaternary, in: .rect(cornerRadius: 20))
    }

    private var days: some View {
        let d = forecast.daily
        let low = d.temperature2mMin.min() ?? 0, high = d.temperature2mMax.max() ?? 1
        return VStack(spacing: 0) {
            ForEach(d.time.indices, id: \.self) { i in
                let c = Conditions(code: d.weatherCode[i])
                HStack(spacing: 12) {
                    Text(i == 0 ? "Today" : local(d.time[i], .dateTime.weekday(.abbreviated)))
                        .font(.headline).frame(width: 60, alignment: .leading)
                    VStack(spacing: 0) {
                        WeatherSymbol(conditions: c).font(.title3)
                        Text(chance(d.precipitationProbabilityMax[i])).font(.caption2.weight(.semibold)).foregroundStyle(.cyan)
                    }
                    .frame(width: 36).accessibilityLabel(c.name)
                    Text(degrees(d.temperature2mMin[i])).foregroundStyle(.secondary).monospacedDigit().frame(width: 44, alignment: .trailing)
                    RangeBar(low: low, high: high, from: d.temperature2mMin[i], to: d.temperature2mMax[i]).accessibilityHidden(true)
                    Text(degrees(d.temperature2mMax[i])).monospacedDigit().frame(width: 44, alignment: .trailing)
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
                if i < d.time.count - 1 { Divider() }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(.fill.quaternary, in: .rect(cornerRadius: 20))
    }

    /// A time as it is where the tour is, which may not be where the phone is.
    private func local(_ seconds: Double, _ format: Date.FormatStyle) -> String {
        var format = format
        format.timeZone = forecast.timeZone
        return Date(timeIntervalSince1970: seconds).formatted(format)
    }

    /// The chance of rain, when it's worth mentioning.
    private func chance(_ percent: Int?) -> String {
        guard let percent, percent >= 20 else { return " " }
        return (Double(percent) / 100).formatted(.percent.precision(.fractionLength(0)))
    }
}

/// One day's low to high, placed along the whole week's.
private struct RangeBar: View {
    let low, high, from, to: Double

    var body: some View {
        GeometryReader { box in
            let span = max(high - low, 1), w = box.size.width
            Capsule().fill(.fill.tertiary)
                .overlay(alignment: .leading) {
                    Capsule().fill(LinearGradient(colors: [.cyan, .yellow, .orange], startPoint: .leading, endPoint: .trailing))
                        .frame(width: max(6, w * (to - from) / span)).offset(x: w * (from - low) / span)
                }
        }
        .frame(height: 5)
    }
}
