const WAIT_MS = 10_000;

/** Three decimals of a degree, about 100 m: enough to find someone, no finer. Gives nothing when
 * the phone cannot say, is refused, or the permission question is left unanswered: a call for
 * help never waits longer than WAIT_MS. */
export function approximateLocation(): Promise<{ lat: number; lon: number } | undefined> {
  return new Promise((resolve) => {
    if (!navigator.geolocation) return resolve(undefined);
    setTimeout(() => resolve(undefined), WAIT_MS);       // the browser's own limit starts only after permission
    const round = (deg: number) => Math.round(deg * 1000) * 100;
    navigator.geolocation.getCurrentPosition(
      (p) => resolve({ lat: round(p.coords.latitude), lon: round(p.coords.longitude) }),
      () => resolve(undefined), { timeout: 8000, maximumAge: 60_000 });
  });
}
