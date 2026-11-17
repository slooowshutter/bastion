"use client";

// The state of the Documents page, held once above the variants: flipping a variant keeps the query, the
// selection and the open columns, so the five show the same thing.

import { useCallback, useMemo, useState } from "react";
import { connectionById, mongoCollections, people, type Connection } from "../../data";
import { docsOf, dynamoQuery, dynamoSampleUser, dynamoScan, find, fsCollection, pipelineOf, runPipeline, type Doc, type DynamoRead, type DynamoResult, type FindResult, type FsQuery, type QueryPart, type QueryText, type Stage } from "./logic";

export type Store = "mongo" | "firestore" | "dynamo";
export type Tab = "documents" | "aggregation" | "indexes";
export type View = "cards" | "grid" | "json";
type Found = Extract<FindResult, { ok: true }>;

export const PAGE = 200;
export const defaultQuery: QueryText = { filter: '{ "processing.status": "failed" }', sort: '{ "received_at": -1 }', project: "", limit: "" };
const explainQuery: QueryText = { filter: '{ "activity.sport_type": "TrailRun" }', sort: "", project: "", limit: "" };

/** Where the cursor stands and what is typed, for the states that open the completion menu. */
export type Typing = { part: QueryPart; text: string };
const typing: Record<string, Typing> = {
    fields: { part: "filter", text: '{ "processing.status": "failed", "activity.s' },
    operators: { part: "filter", text: '{ "processing.status": "failed", "processing.attempts": { "$g' },
    values: { part: "filter", text: '{ "aspect_type": "update", "processing.status": ' },
};

export const docKey = (doc: Doc, index: number): string => {
    const id = doc._id;
    if (id && typeof id === "object" && "$oid" in id) return String((id as { $oid: string }).$oid);
    return id === undefined ? `#${index}` : JSON.stringify(id);
};

const firstFound = (name: string, query: QueryText): Found => {
    const result = find(name, query);
    return result.ok ? result : (find(name, { filter: "", sort: "", project: "", limit: "" }) as Found);
};

export function useDocsModel(state: string | null) {
    const initial = useMemo(() => {
        const store: Store = state === "firestore" ? "firestore" : state === "dynamo" || state === "scan" || state === "dynamo-index" ? "dynamo" : "mongo";
        const tab: Tab = state === "aggregation" ? "aggregation" : state === "indexes" ? "indexes" : "documents";
        const view: View = state === "grid" || state === "nested" ? "grid" : state === "json" ? "json" : "cards";
        const query = state === "explain" ? explainQuery : defaultQuery;
        return { store, tab, view, query, typing: state ? (typing[state] ?? null) : null };
    }, [state]);

    // MongoDB ---------------------------------------------------------------------------------------------------
    const [store, setStoreRaw] = useState<Store>(initial.store);
    const [collection, setCollectionRaw] = useState("strava_webhooks_raw");
    const [tab, setTab] = useState<Tab>(initial.tab);
    const [view, setView] = useState<View>(initial.view);
    const [draft, setDraft] = useState<QueryText>(() => (initial.typing ? { ...initial.query, [initial.typing.part]: initial.typing.text } : initial.query));
    const [applied, setApplied] = useState<QueryText>(initial.query);
    const [result, setResult] = useState<Found>(() => firstFound("strava_webhooks_raw", initial.query));
    const [error, setError] = useState<{ part: QueryPart; message: string } | null>(null);
    const [shown, setShown] = useState(PAGE);
    const [selected, setSelected] = useState<string | null>(() => (state === "document" || state === "grid" || state === "nested" ? docKey(result.docs[0], 0) : null));
    const [nested, setNested] = useState<{ key: string; field: string } | null>(() => (state === "nested" ? { key: docKey(result.docs[0], 0), field: "activity" } : null));
    const [explaining, setExplaining] = useState(state === "explain");
    const [stages, setStages] = useState<Record<string, Stage[]>>(() => Object.fromEntries(mongoCollections.map((item) => [item.name, pipelineOf(item.name)])));
    const [stageFocus, setStageFocus] = useState(0);

    const run = useCallback(
        (query: QueryText = draft, name: string = collection) => {
            const next = find(name, query);
            if (!next.ok) {
                setError({ part: next.part, message: next.error });
                return false;
            }
            setResult(next);
            setApplied(query);
            setError(null);
            setShown(PAGE);
            setSelected(null);
            setNested(null);
            return true;
        },
        [draft, collection],
    );

    const setCollection = useCallback((name: string) => {
        const query = name === "strava_webhooks_raw" ? defaultQuery : { filter: "", sort: "", project: "", limit: "" };
        setStoreRaw("mongo");
        setCollectionRaw(name);
        setDraft(query);
        setResult(firstFound(name, query));
        setApplied(query);
        setError(null);
        setShown(PAGE);
        setSelected(null);
        setNested(null);
        setStageFocus(0);
    }, []);

    const setPart = useCallback((part: QueryPart, text: string) => setDraft((current) => ({ ...current, [part]: text })), []);
    const loadMore = useCallback(() => setShown((count) => Math.min(result.docs.length, count + PAGE)), [result.docs.length]);
    const docs = useMemo(() => result.docs.slice(0, shown), [result.docs, shown]);
    const pipeline = useMemo(() => stages[collection] ?? [], [stages, collection]);
    const outputs = useMemo(() => runPipeline(collection, pipeline), [collection, pipeline]);
    const editStages = useCallback((change: (list: Stage[]) => Stage[]) => setStages((all) => ({ ...all, [collection]: change(all[collection] ?? []) })), [collection]);
    const dirty = JSON.stringify(draft) !== JSON.stringify(applied);

    // Firestore -------------------------------------------------------------------------------------------------
    const [fsPath, setFsPath] = useState<string[]>(() => ["clubs", "paris-running-club", "members", people[0].id]);
    const [fsQuery, setFsQuery] = useState<FsQuery>({ where: [], orderBy: null, limit: "" });
    const openFs = useCallback((path: string[]) => {
        setFsPath((current) => {
            if (path[0] !== current[0]) setFsQuery({ where: [], orderBy: null, limit: "" });
            return path;
        });
    }, []);

    // DynamoDB --------------------------------------------------------------------------------------------------
    const [dynamoReadState, setDynamoRead] = useState<DynamoRead>(() => {
        const user = dynamoSampleUser();
        if (state === "dynamo-index") return { index: "by-token", key: dynamoQuery({ index: "table", key: user, sortOp: "any", sortValue: "" }).items[0]?.token ?? "", sortOp: "any", sortValue: "" };
        return { index: "table", key: user, sortOp: "begins_with", sortValue: "ios-" };
    });
    const [dynamoResult, setDynamoResult] = useState<DynamoResult>(() => dynamoQuery(dynamoReadState));
    const [scanAsk, setScanAsk] = useState(state === "scan");
    const [dynamoShown, setDynamoShown] = useState(40);
    const [dynamoSelected, setDynamoSelected] = useState<string | null>(null);
    const readDynamo = useCallback((read: DynamoRead) => {
        setDynamoRead(read);
        setDynamoResult(dynamoQuery(read));
        setDynamoShown(40);
        setDynamoSelected(null);
    }, []);
    const scanDynamo = useCallback(() => {
        setScanAsk(false);
        setDynamoResult(dynamoScan());
        setDynamoShown(40);
        setDynamoSelected(null);
    }, []);

    const connection: Connection = connectionById.get(store) ?? (connectionById.get("mongo") as Connection);
    const info = mongoCollections.find((item) => item.name === collection) ?? mongoCollections[0];

    return {
        initialTyping: initial.typing,
        store,
        setStore: setStoreRaw,
        connection,
        collection,
        info,
        setCollection,
        tab,
        setTab,
        view,
        setView,
        draft,
        setPart,
        applied,
        dirty,
        run,
        result,
        error,
        docs,
        shown,
        loadMore,
        selected,
        setSelected,
        nested,
        setNested,
        explaining,
        setExplaining,
        pipeline,
        outputs,
        editStages,
        stageFocus,
        setStageFocus,
        fsPath,
        openFs,
        fsQuery,
        setFsQuery,
        dynamoRead: dynamoReadState,
        setDynamoRead,
        readDynamo,
        dynamoResult,
        scanAsk,
        setScanAsk,
        scanDynamo,
        dynamoShown,
        setDynamoShown,
        dynamoSelected,
        setDynamoSelected,
        total: docsOf(collection).length,
        fsRoot: fsCollection(fsPath[0] ?? "clubs"),
    };
}

export type DocsModel = ReturnType<typeof useDocsModel>;
