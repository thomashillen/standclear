// Regular service days (Monday = bit 0). Exceptions qualify trips but
// holiday substitutions do not turn a weekend pattern into weekday service.
export function stationCatalog(info, calendar, exceptions, trips, routes) {
  const { feed_version: feedVersion, feed_start_date: start, feed_end_date: end } = info;
  const days = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"];
  const overrides = new Map(exceptions.map(e => [e.service_id + ":" + e.date, e.exception_type]));
  const service = new Map();
  for (const e of exceptions) {
    if (e.exception_type === "1" && e.date >= start && e.date <= end) service.set(e.service_id, 0);
  }
  for (const row of calendar) {
    const date = new Date(Date.UTC(+start.slice(0, 4), +start.slice(4, 6) - 1, +start.slice(6)));
    for (;; date.setUTCDate(date.getUTCDate() + 1)) {
      const key = date.toISOString().slice(0, 10).replaceAll("-", "");
      if (key > end || key > row.end_date) break;
      const day = (date.getUTCDay() + 6) % 7;
      if (key < row.start_date || row[days[day]] !== "1" || overrides.get(row.service_id + ":" + key) === "2") continue;
      service.set(row.service_id, (service.get(row.service_id) ?? 0) | (1 << day));
    }
  }
  const eligible = new Map();
  for (const trip of trips) {
    const route = ["6X", "7X", "FX"].includes(trip.route_id) ? trip.route_id.slice(0, -1) : trip.route_id;
    if (service.has(trip.service_id) && routes.includes(route)) {
      eligible.set(trip.trip_id, { route, mask: service.get(trip.service_id) });
    }
  }
  const calls = new Map();
  return {
    record(trip, platform) {
      const pattern = eligible.get(trip);
      if (!pattern) return;
      if (!calls.has(platform)) calls.set(platform, new Map());
      const memberships = calls.get(platform);
      memberships.set(pattern.route, (memberships.get(pattern.route) ?? 0) | pattern.mask);
    },
    finish(stops) {
      const parents = new Map();
      for (const [platform, memberships] of calls) {
        const id = stops[platform].parent;
        const { name, lat, lng } = stops[id];
        if (!name || !Number.isFinite(lat) || !Number.isFinite(lng) || Math.abs(lat) > 90 || Math.abs(lng) > 180) {
          throw new Error("Invalid scheduled station " + id);
        }
        if (!parents.has(id)) parents.set(id, { id, name, lat, lng, routeDays: {} });
        const { routeDays } = parents.get(id);
        for (const [route, mask] of memberships) routeDays[route] = (routeDays[route] ?? 0) | mask;
      }
      const stations = [...parents.keys()].sort().map(id => parents.get(id));
      if (!stations.length) throw new Error("Empty scheduled station catalog");
      return { version: 1, feedVersion, start, end, stations };
    },
  };
}

// The MTA file uses unquoted fields. Reject other dialects instead of
// shifting a platform ID into a time column or silently losing calls.
export function stopTimeReader(header) {
  const columns = header.replace(/^\uFEFF/, "").split(",");
  if (header.includes('"') || columns.some(c => !c || c !== c.trim()) ||
      new Set(columns).size !== columns.length) throw new Error("Ambiguous stop_times header");
  const [trip, stop, sequence] = ["trip_id", "stop_id", "stop_sequence"].map(key => columns.indexOf(key));
  if ([trip, stop, sequence].includes(-1)) throw new Error("Missing stop_times column");
  return line => {
    const fields = line.split(",");
    if (line.includes('"') || fields.length !== columns.length || !fields[trip].trim() ||
        !fields[stop].trim() || !/^\d+$/.test(fields[sequence])) throw new Error("Unsupported stop_times row");
    return { tripId: fields[trip], sid: fields[stop], seq: Number(fields[sequence]) };
  };
}
