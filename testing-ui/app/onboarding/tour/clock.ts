// The sample workspace lives in the afternoon: its last turn is at 2:21 PM, so a reply in the tour must not say 4:13 AM.
// The shared fake replies read the clock themselves (`new Date()` in shared/ide-state.tsx, which this card may not change),
// so the tour's page runs its own clock: the real one, moved to start at 2:21 PM today, and moving on from there.
// Only `new Date()` with no argument and `Date.now()` move, by one fixed amount, so every duration stays true; a date made
// from a value is untouched. It is this page's alone: the tour is its own route, loaded in its own window.

const SAMPLE = { hour: 14, minute: 21, second: 5 };

type Host = Window & { __sampleClock?: boolean };

if (typeof window !== "undefined" && !(window as Host).__sampleClock) {
    (window as Host).__sampleClock = true;
    const Real = window.Date;
    const start = new Real();
    start.setHours(SAMPLE.hour, SAMPLE.minute, SAMPLE.second, 0);
    const shift = start.getTime() - Real.now();
    window.Date = new Proxy(Real, {
        construct: (target, args, newTarget) => Reflect.construct(target, args.length ? args : [Real.now() + shift], newTarget),
        get: (target, key, receiver) => (key === "now" ? () => Real.now() + shift : Reflect.get(target, key, receiver)),
    });
}

export {};
