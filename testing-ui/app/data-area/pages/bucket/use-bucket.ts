"use client";

// The state of the S3 browser, shared by the five variants: where the owner is, the pages loaded, the sort, the search,
// the selection, the walks that count ("Get info", a search inside names, "Load all"), the transfers (uploads in parts,
// moves, deletes), edits per connection, and the sheet in front. Only the drawing differs between variants.

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { NOW, hash, runningMove, seeded, uploads as runningUploads, type S3Object } from "../../data";
import { fmt, say } from "../../kit";
import {
    PAGE,
    PART_BYTES,
    WALK_CAP,
    bucketOf,
    connectionOf,
    effectiveKeys,
    fileInfo,
    keysUnder,
    leaf,
    linkKey,
    listPages,
    parentOf,
    typeFromExtension,
    wrongTypeKey,
    type Changes,
    type FileInfo,
    type Listing,
    type Place,
    type RestoreTier,
    type Version,
} from "./logic";

export type SortBy = "name" | "size" | "modified";
export type Sort = { by: SortBy; dir: "asc" | "desc" };
export type Selection = { bucket: string; kind: "object" | "folder" | "bucket"; key: string } | null;

export type Upload = { id: string; kind: "upload"; bucket: string; prefix: string; name: string; size: number; type: string; parts: number; progress: number; failedPart: number | null; resend: number; speed: number; state: "running" | "done" };
export type Move = { id: string; kind: "move"; bucket: string; from: string; to: string; total: number; done: number; state: "running" | "done" | "stopped" };
export type Delete = { id: string; kind: "delete"; bucket: string; prefix: string; total: number; done: number; state: "running" | "done" };
export type Transfer = Upload | Move | Delete;

/** A walk over every key under a prefix, 1,000 a request: "Get info" on a folder (12.5). */
export type Walk = { id: string; bucket: string; prefix: string; read: number; total: number; state: "running" | "done" | "stopped" };
export type NamesWalk = Walk & { needle: string };
export type LinkMade = { id: string; bucket: string; key: string; seconds: number; made: number };

export type SheetState =
    | { kind: "link"; bucket: string; key: string }
    | { kind: "delete"; bucket: string; key: string; folder: boolean }
    | { kind: "move"; bucket: string; key: string; folder: boolean; to?: string }
    | { kind: "edits"; connection: string; then?: () => void; reason?: string }
    | { kind: "new-folder"; bucket: string; prefix: string }
    | { kind: "restore"; bucket: string; key: string }
    | null;

export type Row =
    | { kind: "folder"; id: string; key: string; name: string; bucket: string }
    | { kind: "file"; id: string; key: string; name: string; bucket: string; info: FileInfo }
    | { kind: "version"; id: string; key: string; name: string; bucket: string; info: FileInfo; version: Version };

/** The UI that a state of the page opens (`?state=`), for the variants that have it. */
export type InitialUi = { transfers: boolean; drop: boolean; scrollEnd: boolean };

type Init = {
    place: Place;
    selection?: Selection;
    pages?: number;
    sort?: Sort;
    query?: string;
    names?: boolean;
    versions?: boolean;
    edits?: string[];
    walk?: { prefix: string; done: boolean };
    transfers?: "uploads" | "move";
    sheet?: SheetState;
    ui?: Partial<InitialUi>;
};

const media = "fitfight-media";
const exportsBucket = "fitfight-exports";

/** What each state of the page opens on. Without a state: the avatars, with the file of the wrong type selected. */
function initFor(state: string | null): Init {
    switch (state) {
        case "root":
            return { place: { bucket: media, prefix: "" } };
        case "more":
            return { place: { bucket: media, prefix: "tmp/resize-cache/" }, pages: 2, ui: { scrollEnd: true } };
        case "sorted":
            return { place: { bucket: media, prefix: "tmp/resize-cache/" }, pages: 3, sort: { by: "size", dir: "desc" } };
        case "search":
            return { place: { bucket: media, prefix: "avatars/" }, query: "a3" };
        case "search-names":
            return { place: { bucket: media, prefix: "" }, query: "intro", names: true };
        case "info":
            return { place: { bucket: media, prefix: "" }, selection: { bucket: media, kind: "folder", key: "tmp/" }, walk: { prefix: "tmp/", done: false } };
        case "info-done":
            return { place: { bucket: media, prefix: "" }, selection: { bucket: media, kind: "folder", key: "tmp/" }, walk: { prefix: "tmp/", done: true } };
        case "versions":
            return { place: { bucket: exportsBucket, prefix: "exports/2026/11/" }, versions: true, selection: { bucket: exportsBucket, kind: "object", key: "exports/2026/11/daily-totals-2026-11-03.csv" } };
        case "archived":
            return { place: { bucket: exportsBucket, prefix: "backups/postgres/" }, selection: { bucket: exportsBucket, kind: "object", key: "backups/postgres/fitfight-2026-04-12.dump" } };
        case "uploads":
            return { place: { bucket: "fitfight-uploads", prefix: "season-recap/2026/" }, edits: ["r2-media"], transfers: "uploads", ui: { transfers: true } };
        case "drop":
            return { place: { bucket: media, prefix: "group-images/" }, edits: ["r2-media"], ui: { drop: true } };
        case "link":
            return { place: { bucket: media, prefix: "avatars/" }, selection: { bucket: media, kind: "object", key: linkKey }, sheet: { kind: "link", bucket: media, key: linkKey } };
        case "move":
            return { place: { bucket: media, prefix: "" }, edits: ["r2-media"], transfers: "move", selection: { bucket: media, kind: "folder", key: "tmp/" }, ui: { transfers: true } };
        case "delete":
            return { place: { bucket: media, prefix: "" }, edits: ["r2-media"], selection: { bucket: media, kind: "folder", key: "tmp/" }, walk: { prefix: "tmp/", done: true }, sheet: { kind: "delete", bucket: media, key: "tmp/", folder: true } };
        case "delete-prod":
            return { place: { bucket: exportsBucket, prefix: "exports/2026/" }, edits: ["s3-exports"], selection: { bucket: exportsBucket, kind: "folder", key: "exports/2026/09/" }, walk: { prefix: "exports/2026/09/", done: true }, sheet: { kind: "delete", bucket: exportsBucket, key: "exports/2026/09/", folder: true } };
        case "bucket":
            return { place: { bucket: media, prefix: "" }, selection: { bucket: media, kind: "bucket", key: "" } };
        case "edits":
            return { place: { bucket: exportsBucket, prefix: "" }, sheet: { kind: "edits", connection: "s3-exports" } };
        case "wrong-type":
        default:
            return { place: { bucket: media, prefix: "avatars/" }, selection: { bucket: media, kind: "object", key: wrongTypeKey } };
    }
}

export const bucketStates = ["root", "wrong-type", "more", "sorted", "search", "search-names", "info", "info-done", "versions", "archived", "uploads", "drop", "link", "move", "delete", "delete-prod", "bucket", "edits"];

const newId = () => Math.random().toString(36).slice(2, 10);
const splitDestination = (destination: string) => {
    const at = destination.indexOf("/");
    return { bucket: destination.slice(0, at), prefix: destination.slice(at + 1) };
};

function seededUploads(): Upload[] {
    return runningUploads.map((upload, index) => {
        const { bucket, prefix } = splitDestination(upload.destination);
        const done = upload.partsDone >= upload.parts;
        // partsDone counts the parts that arrived; the failed one was tried too, so the walk through the parts is one further.
        const progress = upload.failedPart ? upload.partsDone + 1 : upload.partsDone;
        return {
            id: `seed-upload-${index}`,
            kind: "upload",
            bucket,
            prefix,
            name: upload.name,
            size: upload.size,
            type: typeFromExtension(upload.name) ?? "application/octet-stream",
            parts: upload.parts,
            progress: done ? upload.parts : progress,
            failedPart: upload.failedPart,
            resend: 0,
            speed: parseFloat(upload.speed || "7") * 1_000_000,
            state: done ? "done" : "running",
        };
    });
}

function uploadedObject(upload: Upload, made: number): S3Object {
    const random = seeded(hash(upload.name));
    return {
        key: upload.prefix + upload.name,
        size: upload.size,
        modified: new Date(made).toISOString(),
        etag: Array.from({ length: 32 }, () => Math.floor(random() * 16).toString(16)).join("") + (upload.parts > 1 ? `-${upload.parts}` : ""),
        type: upload.type,
        storageClass: "STANDARD",
        meta: { "uploaded-by": "marc (Pitwall)" },
    };
}

export function useBucket(state: string | null) {
    const [init] = useState(() => initFor(state));
    const [place, setPlace] = useState<Place>(init.place);
    const [pages, setPages] = useState(init.pages ?? 1);
    const [loadingMore, setLoadingMore] = useState(false);
    const [loadingAll, setLoadingAll] = useState(false);
    const [sort, setSortState] = useState<Sort>(init.sort ?? { by: "name", dir: "asc" });
    const [query, setQueryState] = useState(init.query ?? "");
    const [namesMode, setNamesMode] = useState(Boolean(init.names));
    const [showVersions, setShowVersions] = useState(Boolean(init.versions));
    const [selection, setSelection] = useState<Selection>(init.selection ?? null);
    const [edits, setEdits] = useState<Set<string>>(() => new Set(init.edits ?? []));
    const [sheet, setSheet] = useState<SheetState>(init.sheet ?? null);
    const [transfers, setTransfers] = useState<Transfer[]>(() => {
        if (init.transfers === "uploads") return seededUploads();
        if (init.transfers === "move") return [{ id: "seed-move", kind: "move", bucket: media, from: runningMove.from, to: runningMove.to, total: runningMove.total, done: runningMove.done, state: "running" }];
        return [];
    });
    const [added, setAdded] = useState<{ bucket: string; object: S3Object }[]>(() =>
        init.transfers === "uploads"
            ? seededUploads()
                  .filter((upload) => upload.state === "done")
                  .map((upload) => ({ bucket: upload.bucket, object: uploadedObject(upload, NOW - 9 * 60_000) }))
            : [],
    );
    const [removed, setRemoved] = useState<{ keys: string[]; prefixes: string[] }>({ keys: [], prefixes: [] });
    const [types, setTypes] = useState<Map<string, string>>(() => new Map());
    const [restoring, setRestoring] = useState<Map<string, { tier: RestoreTier; at: number }>>(() => new Map());
    const [promoted, setPromoted] = useState<Map<string, { version: Version; at: number }>>(() => new Map());
    const [links, setLinks] = useState<LinkMade[]>([]);

    // Changes and the effective keys of each bucket ---------------------------------------------------------------------

    const moveSignature = transfers
        .filter((transfer) => transfer.kind !== "upload")
        .map((transfer) => (transfer.kind === "move" ? `m${transfer.bucket}${transfer.from}${transfer.to}${transfer.done}` : `d${transfer.bucket}${transfer.prefix}${transfer.done}`))
        .join("|");
    const keysOf = useMemo(() => {
        const cache = new Map<string, S3Object[]>();
        return (bucket: string) => {
            const cached = cache.get(bucket);
            if (cached) return cached;
            const changes: Changes = {
                added: added.filter((item) => item.bucket === bucket).map((item) => item.object),
                removedKeys: new Set(removed.keys.filter((key) => key.startsWith(`${bucket}/`)).map((key) => key.slice(bucket.length + 1))),
                removedPrefixes: removed.prefixes.filter((key) => key.startsWith(`${bucket}/`)).map((key) => key.slice(bucket.length + 1)),
                moves: transfers.flatMap((transfer) => (transfer.kind === "move" && transfer.bucket === bucket ? [{ from: transfer.from, to: transfer.to, done: transfer.done }] : [])),
                deletes: transfers.flatMap((transfer) => (transfer.kind === "delete" && transfer.bucket === bucket ? [{ prefix: transfer.prefix, done: transfer.done }] : [])),
                types: new Map([...types].filter(([key]) => key.startsWith(`${bucket}/`)).map(([key, type]) => [key.slice(bucket.length + 1), type])),
            };
            const empty = !changes.added.length && !changes.removedKeys.size && !changes.removedPrefixes.length && !changes.moves.length && !changes.deletes.length && !changes.types.size;
            const keys = effectiveKeys(bucket, empty ? undefined : changes);
            cache.set(bucket, keys);
            return keys;
        };
        // moveSignature stands for the moves and deletes: the uploads' progress must not rebuild the key lists.
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [added, removed, types, moveSignature]);

    const infoOf = useCallback(
        (bucket: string, object: S3Object): FileInfo => {
            const info = fileInfo(bucketOf(bucket), object);
            const promotion = promoted.get(`${bucket}/${object.key}`);
            if (!promotion || !info.versions) return info;
            const versions = [{ ...promotion.version, id: `${promotion.version.id.slice(0, 20)}${hash(object.key).toString(36).slice(0, 12)}`, modified: new Date(promotion.at).toISOString(), latest: true, marker: false }, ...info.versions.map((version) => ({ ...version, latest: false }))];
            return { ...info, versions, deleted: false, modified: versions[0].modified, object: { ...object, size: promotion.version.size } };
        },
        [promoted],
    );

    // The listing of the place, and of any other place (the columns, the second pane) ------------------------------------

    const listingPrefix = query && !namesMode ? place.prefix + query : place.prefix;
    const listing = useMemo(() => listPages(keysOf(place.bucket), listingPrefix, pages), [keysOf, place.bucket, listingPrefix, pages]);

    const rowsOf = useCallback(
        (bucket: string, base: string, list: Listing, order: Sort = { by: "name", dir: "asc" }) => {
            const folders: Row[] = list.folders.map((key) => ({ kind: "folder", id: `${bucket}/${key}`, key, name: key.slice(base.length), bucket }));
            const infos = list.objects.map((object) => infoOf(bucket, object));
            const hidden = infos.filter((info) => info.deleted).length;
            const shown = showVersions ? infos : infos.filter((info) => !info.deleted);
            if (order.by !== "name") {
                const sign = order.dir === "asc" ? 1 : -1;
                shown.sort((a, b) => sign * (order.by === "size" ? a.object.size - b.object.size : Date.parse(a.modified) - Date.parse(b.modified)) || (a.object.key < b.object.key ? -1 : 1));
            }
            const files: Row[] = shown.flatMap((info) => {
                const row: Row = { kind: "file", id: `${bucket}/${info.object.key}`, key: info.object.key, name: info.object.key.slice(base.length), bucket, info };
                if (!showVersions || !info.versions) return [row];
                const older = info.versions.slice(1).map((version): Row => ({ kind: "version", id: `${bucket}/${info.object.key}#${version.id}`, key: info.object.key, name: info.object.key.slice(base.length), bucket, info, version }));
                return [row, ...older];
            });
            return { rows: [...folders, ...files], hiddenDeleted: showVersions ? 0 : hidden, loaded: list.folders.length + list.objects.length, more: list.next !== null };
        },
        [infoOf, showVersions],
    );

    const view = useMemo(() => rowsOf(place.bucket, place.prefix, listing, sort), [rowsOf, place, listing, sort]);
    const levelOf = useCallback((bucket: string, prefix: string, count = 1) => rowsOf(bucket, prefix, listPages(keysOf(bucket), prefix, count)), [rowsOf, keysOf]);

    // Walks: Get info, a search inside names, Load all ----------------------------------------------------------------

    const [walks, setWalks] = useState<Walk[]>(() => {
        if (!init.walk) return [];
        const total = keysUnder(keysOf(init.place.bucket), init.walk.prefix).length;
        return [{ id: `${init.place.bucket}/${init.walk.prefix}`, bucket: init.place.bucket, prefix: init.walk.prefix, read: init.walk.done ? total : 0, total, state: init.walk.done ? "done" : "running" }];
    });
    const [namesWalk, setNamesWalk] = useState<NamesWalk | null>(() => {
        if (!init.names) return null;
        const total = Math.min(WALK_CAP, keysUnder(keysOf(init.place.bucket), init.place.prefix).length);
        return { id: "names", bucket: init.place.bucket, prefix: init.place.prefix, needle: init.query ?? "", read: total, total, state: "done" };
    });

    const walkOf = useCallback((bucket: string, prefix: string) => walks.find((walk) => walk.bucket === bucket && walk.prefix === prefix) ?? null, [walks]);
    const getInfo = useCallback(
        (bucket: string, prefix: string) => {
            const total = keysUnder(keysOf(bucket), prefix).length;
            setWalks((list) => [...list.filter((walk) => !(walk.bucket === bucket && walk.prefix === prefix)), { id: `${bucket}/${prefix}`, bucket, prefix, read: 0, total, state: "running" }]);
        },
        [keysOf],
    );
    const stopWalk = useCallback((id: string) => setWalks((list) => list.map((walk) => (walk.id === id && walk.state === "running" ? { ...walk, state: "stopped" } : walk))), []);

    const startNames = useCallback(
        (needle: string) => {
            const total = Math.min(WALK_CAP, keysUnder(keysOf(place.bucket), place.prefix).length);
            setNamesWalk({ id: "names", bucket: place.bucket, prefix: place.prefix, needle, read: 0, total, state: "running" });
        },
        [keysOf, place],
    );
    const namesRows = useMemo(() => {
        if (!namesMode || !namesWalk) return null;
        const needle = namesWalk.needle.toLowerCase();
        const read = keysUnder(keysOf(namesWalk.bucket), namesWalk.prefix).slice(0, namesWalk.read);
        const found = read.filter((object) => leaf(object.key).toLowerCase().includes(needle));
        return rowsOf(namesWalk.bucket, namesWalk.prefix, { folders: [], objects: found, next: null }, sort);
    }, [namesMode, namesWalk, keysOf, rowsOf, sort]);

    // One clock for everything that runs: walks read 1,000 keys a request, transfers move on.
    const tick = useRef(0);
    const running = walks.some((walk) => walk.state === "running") || namesWalk?.state === "running" || loadingAll || transfers.some((transfer) => transfer.state === "running");
    useEffect(() => {
        if (!running) return;
        const id = setInterval(() => {
            tick.current++;
            const request = tick.current % 2 === 0;
            if (request) {
                setWalks((list) => list.map((walk) => (walk.state !== "running" ? walk : walk.read + PAGE >= walk.total ? { ...walk, read: walk.total, state: "done" } : { ...walk, read: walk.read + PAGE })));
                setNamesWalk((walk) => (!walk || walk.state !== "running" ? walk : walk.read + PAGE >= walk.total ? { ...walk, read: walk.total, state: "done" } : { ...walk, read: walk.read + PAGE }));
                if (loadingAll) setPages((count) => count + 1);
            }
            setTransfers((list) =>
                list.map((transfer): Transfer => {
                    if (transfer.state !== "running") return transfer;
                    if (transfer.kind === "upload") {
                        const progress = Math.min(transfer.parts, transfer.progress + (transfer.parts > 1 ? 0.11 : 0.06));
                        const resend = transfer.failedPart !== null ? transfer.resend + 0.05 : 0;
                        const failedPart = transfer.failedPart !== null && resend >= 1 ? null : transfer.failedPart;
                        return { ...transfer, progress, resend: failedPart === null ? 0 : resend, failedPart, state: progress >= transfer.parts && failedPart === null ? "done" : "running" };
                    }
                    if (transfer.kind === "move") {
                        const done = Math.min(transfer.total, transfer.done + 140);
                        return { ...transfer, done, state: done >= transfer.total ? "done" : "running" };
                    }
                    if (!request) return transfer;
                    const done = Math.min(transfer.total, transfer.done + PAGE);
                    return { ...transfer, done, state: done >= transfer.total ? "done" : "running" };
                }),
            );
        }, 160);
        return () => clearInterval(id);
    }, [running, loadingAll]);

    // What a transfer leaves when it ends: the uploaded file in its folder, and a word at the bottom of the screen.
    const ended = useRef(new Set(transfers.filter((transfer) => transfer.state !== "running").map((transfer) => transfer.id)));
    useEffect(() => {
        const finished = transfers.filter((transfer) => transfer.state === "done" && !ended.current.has(transfer.id));
        if (!finished.length) return;
        for (const transfer of finished) ended.current.add(transfer.id);
        const uploaded = finished.filter((transfer): transfer is Upload => transfer.kind === "upload");
        if (uploaded.length) {
            setAdded((list) => [...list, ...uploaded.map((item) => ({ bucket: item.bucket, object: uploadedObject(item, Date.now()) }))]);
            say(uploaded.length === 1 ? `Uploaded ${uploaded[0].name}` : `Uploaded ${uploaded.length} files`);
        }
        for (const transfer of finished) {
            if (transfer.kind === "move") say(`Moved ${fmt.int(transfer.total)} files to ${transfer.to}`);
            if (transfer.kind === "delete") say(`Deleted ${fmt.int(transfer.total)} files under ${transfer.prefix}`);
        }
    }, [transfers]);

    // "Load all" lists the whole folder first, up to 100,000 keys (12.5).
    useEffect(() => {
        if (loadingAll && (listing.next === null || listing.pages * PAGE >= WALK_CAP)) setLoadingAll(false);
    }, [loadingAll, listing]);

    // Moving around ---------------------------------------------------------------------------------------------------

    const resetListing = () => {
        setPages(1);
        setLoadingAll(false);
        setLoadingMore(false);
    };
    const openFolder = useCallback((bucket: string, prefix: string) => {
        setPlace({ bucket, prefix });
        resetListing();
        setQueryState("");
        setNamesMode(false);
        setNamesWalk(null);
        setSelection((current) => (current && current.bucket === bucket && current.kind === "folder" && current.key === prefix ? null : current?.kind === "bucket" ? null : current && current.bucket === bucket && current.key.startsWith(prefix) ? current : null));
    }, []);
    const openBucket = useCallback((bucket: string) => {
        setPlace({ bucket, prefix: "" });
        resetListing();
        setQueryState("");
        setNamesMode(false);
        setNamesWalk(null);
        setSelection(null);
        if (!bucketOf(bucket).versions) setShowVersions(false);
    }, []);
    const up = useCallback(() => {
        if (place.prefix) openFolder(place.bucket, parentOf(place.prefix));
    }, [place, openFolder]);

    const loadMore = useCallback(() => {
        if (listing.next === null || loadingMore) return;
        setLoadingMore(true);
        // One request: the next 1,000 keys come back after the round trip.
        setTimeout(() => {
            setPages((count) => count + 1);
            setLoadingMore(false);
        }, 380);
    }, [listing.next, loadingMore]);
    const loadAll = useCallback(() => setLoadingAll(true), []);
    const stopLoadAll = useCallback(() => setLoadingAll(false), []);

    const setSort = useCallback((next: Sort) => setSortState(next), []);
    const setQuery = useCallback(
        (text: string) => {
            setQueryState(text);
            setPages(1);
            if (!text) {
                setNamesMode(false);
                setNamesWalk(null);
            } else if (namesMode) startNames(text);
        },
        [namesMode, startNames],
    );
    const searchNames = useCallback(() => {
        if (!query) return;
        setNamesMode(true);
        startNames(query);
    }, [query, startNames]);
    const searchByStart = useCallback(() => {
        setNamesMode(false);
        setNamesWalk(null);
    }, []);
    const stopNames = useCallback(() => setNamesWalk((walk) => (walk && walk.state === "running" ? { ...walk, state: "stopped" } : walk)), []);

    // Edits -----------------------------------------------------------------------------------------------------------

    const bucket = bucketOf(place.bucket);
    const connection = connectionOf(bucket);
    const production = connection.tag === "production";
    const editsOn = (bucketName: string) => edits.has(bucketOf(bucketName).connection);
    const setEditsFor = useCallback((connectionId: string, on: boolean) => {
        setEdits((set) => {
            const next = new Set(set);
            if (on) next.add(connectionId);
            else next.delete(connectionId);
            return next;
        });
    }, []);
    /** Runs `action` when edits are on for the bucket; otherwise asks to turn them on first. */
    const withEdits = (bucketName: string, action: () => void, reason?: string) => {
        const id = bucketOf(bucketName).connection;
        if (edits.has(id)) action();
        else setSheet({ kind: "edits", connection: id, then: action, reason });
    };

    // Actions ---------------------------------------------------------------------------------------------------------

    const upload = (files: { name: string; size: number }[], bucketName = place.bucket, prefix = place.prefix) =>
        withEdits(
            bucketName,
            () => {
                const list: Upload[] = files.map((file) => ({
                    id: newId(),
                    kind: "upload",
                    bucket: bucketName,
                    prefix,
                    name: file.name,
                    size: file.size,
                    type: typeFromExtension(file.name) ?? "application/octet-stream",
                    parts: file.size > PART_BYTES ? Math.ceil(file.size / PART_BYTES) : 1,
                    progress: 0,
                    failedPart: null,
                    resend: 0,
                    speed: 7_400_000,
                    state: "running",
                }));
                setTransfers((current) => [...list, ...current]);
            },
            "to upload",
        );

    const startMove = (bucketName: string, from: string, to: string) => {
        if (from.endsWith("/")) {
            const total = keysUnder(keysOf(bucketName), from).length;
            setTransfers((current) => [{ id: newId(), kind: "move", bucket: bucketName, from, to, total, done: 0, state: "running" }, ...current]);
            if (selection?.key === from) setSelection(null);
            return;
        }
        const object = keysOf(bucketName).find((item) => item.key === from);
        if (!object) return;
        setRemoved((current) => ({ ...current, keys: [...current.keys, `${bucketName}/${from}`] }));
        setAdded((current) => [...current, { bucket: bucketName, object: { ...object, key: to, modified: new Date().toISOString() } }]);
        setSelection({ bucket: bucketName, kind: "object", key: to });
        say(`Moved to ${to}: copied, then deleted`);
    };
    const stopMove = (id: string) => setTransfers((list) => list.map((transfer) => (transfer.id === id && transfer.kind === "move" && transfer.state === "running" ? { ...transfer, state: "stopped" } : transfer)));

    const startDelete = (bucketName: string, key: string) => {
        if (key.endsWith("/")) {
            const total = keysUnder(keysOf(bucketName), key).length;
            setTransfers((current) => [{ id: newId(), kind: "delete", bucket: bucketName, prefix: key, total, done: 0, state: "running" }, ...current]);
        } else {
            setRemoved((current) => ({ ...current, keys: [...current.keys, `${bucketName}/${key}`] }));
            say(`Deleted ${leaf(key)}`);
        }
        if (selection && selection.bucket === bucketName && selection.key.startsWith(key)) setSelection(null);
    };

    const newFolder = (bucketName: string, prefix: string, name: string) => {
        const key = `${prefix}${name.replace(/^\/+|\/+$/g, "")}/`;
        setAdded((current) => [...current, { bucket: bucketName, object: { key, size: 0, modified: new Date().toISOString(), etag: "d41d8cd98f00b204e9800998ecf8427e", type: "application/x-directory", storageClass: "STANDARD" } }]);
        say(`Made ${key}, an empty object that ends in /`);
    };

    const setTypeFromExtension = (bucketName: string, key: string) =>
        withEdits(bucketName, () => {
            const type = typeFromExtension(key);
            if (!type) return;
            setTypes((current) => new Map(current).set(`${bucketName}/${key}`, type));
            say(`Type set to ${type}: browsers show it now`);
        });

    const restore = (bucketName: string, key: string, tier: RestoreTier) => {
        setRestoring((current) => new Map(current).set(`${bucketName}/${key}`, { tier, at: Date.now() }));
        say(`Restore asked: ${tier.time}`);
    };

    const restoreVersion = (bucketName: string, key: string, version: Version) =>
        withEdits(bucketName, () => {
            setPromoted((current) => new Map(current).set(`${bucketName}/${key}`, { version, at: Date.now() }));
            say(`Version of ${fmt.local(version.modified)} copied back as the newest`);
        });

    const makeLink = (bucketName: string, key: string, seconds: number) => {
        const link: LinkMade = { id: newId(), bucket: bucketName, key, seconds, made: Date.now() };
        setLinks((current) => [link, ...current.filter((item) => !(item.bucket === bucketName && item.key === key))].slice(0, 6));
        return link;
    };

    // What is selected ---------------------------------------------------------------------------------------------------

    const selectedInfo = useMemo(() => {
        if (!selection || selection.kind !== "object") return null;
        const object = keysOf(selection.bucket).find((item) => item.key === selection.key);
        return object ? infoOf(selection.bucket, object) : null;
    }, [selection, keysOf, infoOf]);

    const select = useCallback((next: Selection) => setSelection(next), []);
    const rows = namesRows?.rows ?? view.rows;

    /** Where a folder stands right now: a count running, a move from or to it, a delete. */
    const folderState = useCallback(
        (bucketName: string, prefix: string) => {
            const walk = walkOf(bucketName, prefix);
            const move = transfers.find((transfer): transfer is Move => transfer.kind === "move" && transfer.bucket === bucketName && transfer.state === "running" && (transfer.from.startsWith(prefix) || transfer.to.startsWith(prefix)));
            const del = transfers.find((transfer): transfer is Delete => transfer.kind === "delete" && transfer.bucket === bucketName && transfer.state === "running" && transfer.prefix.startsWith(prefix));
            return { walk, move: move ? { transfer: move, role: move.from.startsWith(prefix) ? ("from" as const) : ("to" as const) } : null, del: del ?? null };
        },
        [walkOf, transfers],
    );

    return {
        place,
        bucket,
        connection,
        production,
        listing,
        rows,
        hiddenDeleted: namesRows ? 0 : view.hiddenDeleted,
        loaded: view.loaded,
        loadingMore,
        loadingAll,
        loadMore,
        loadAll,
        stopLoadAll,
        sort,
        setSort,
        query,
        setQuery,
        namesMode,
        namesWalk,
        searchNames,
        searchByStart,
        stopNames,
        showVersions,
        setShowVersions,
        selection,
        select,
        selectedInfo,
        openFolder,
        openBucket,
        up,
        levelOf,
        keysOf,
        infoOf,
        walks,
        walkOf,
        getInfo,
        stopWalk,
        folderState,
        transfers,
        stopMove,
        clearDone: () => setTransfers((list) => list.filter((transfer) => transfer.state === "running")),
        edits,
        editsOn,
        setEditsFor,
        withEdits,
        sheet,
        setSheet,
        upload,
        startMove,
        startDelete,
        newFolder,
        setTypeFromExtension,
        restoring,
        restore,
        restoreVersion,
        links,
        makeLink,
        initialUi: { transfers: false, drop: false, scrollEnd: false, ...init.ui } as InitialUi,
    };
}

export type BucketApi = ReturnType<typeof useBucket>;
