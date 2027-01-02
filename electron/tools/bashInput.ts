/** The shortest limit a command can be given. */
export const BASH_MIN_TIMEOUT_MS = 1_000;

export const BASH_MIN_TIMEOUT_MESSAGE =
    'Too small: timeout_ms is in milliseconds and at least 1000 (one second); 120 seconds is 120000';

/** The other names a limit comes under, the ones that say their unit first. */
const BASH_TIMEOUT_NAMES = ['timeoutSeconds', 'timeout_seconds', 'timeout'] as const;

/**
 * The limit in the place of the yes or no beside it: some models write
 * `run_in_background: 30000` and mean the 30 seconds (#1836). 0 and 1 are a
 * yes or no.
 */
const limitInBackground = (input: object): number | undefined => {
    const v = (input as Record<string, unknown>).run_in_background;
    const n = typeof v === 'string' && /^\d+(\.\d+)?$/.test(v) ? Number(v) : v;
    return typeof n === 'number' && n !== 0 && n !== 1 ? n : undefined;
};

/** Whether the limit is written in one of the other places bashInput reads. */
export const hasBashTimeoutAlias = (input: object): boolean =>
    BASH_TIMEOUT_NAMES.some(name => name in input) || limitInBackground(input) !== undefined;

/**
 * Bash's input with a `timeout` read as the `timeout_ms` it is now: models
 * still write that name, from habit or from an older chat. It says no unit,
 * so its size does: under 1000 is seconds (at most the ten minutes a command
 * may have), the rest is milliseconds. `timeoutSeconds` and `timeout_seconds`,
 * other harnesses' names (#1629), are seconds whatever their size; dropped,
 * the command ran under the default limit. A number in `run_in_background` is
 * read as a `timeout` too. An explicit `timeout_ms` wins.
 * Whatever is no number stays as it is and the schema refuses it. The same
 * as Go's bashInput (bash_input.go).
 */
export function bashInput(input: unknown): unknown {
    if (!input || typeof input !== 'object' || Array.isArray(input) || !hasBashTimeoutAlias(input)) return input;
    const rest = { ...(input as Record<string, unknown>) };
    let name: string | undefined;
    let limit: unknown;
    for (const alias of BASH_TIMEOUT_NAMES) {
        if (name === undefined && rest[alias] !== null && rest[alias] !== undefined) {
            name = alias;
            limit = rest[alias];
        }
        delete rest[alias];
    }
    const misplaced = limitInBackground(rest);
    if (misplaced !== undefined) {
        delete rest.run_in_background;
        if (name === undefined && misplaced > 0) {
            name = 'timeout';
            limit = misplaced;
        }
    }
    if ('timeout_ms' in rest || name === undefined) return rest;
    const n = typeof limit === 'string' && /^\d+(\.\d+)?$/.test(limit) ? Number(limit) : limit;
    const seconds = typeof n === 'number' && n > 0 && (name !== 'timeout' || n < 1_000);
    return { ...rest, timeout_ms: seconds ? Math.min(Math.round((n as number) * 1_000), 600_000) : n };
}
