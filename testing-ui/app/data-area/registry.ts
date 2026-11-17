"use client";

// Every Data page, for the dock: the order is the order of the "+" menu and of the review.

import type { DataPageModule } from "./shell";
import * as home from "./pages/home";
import * as sqlRows from "./pages/sql-rows";
import * as sqlStructure from "./pages/sql-structure";
import * as sqlConsole from "./pages/sql-console";
import * as warehouseTable from "./pages/warehouse-table";
import * as warehousePictures from "./pages/warehouse-pictures";
import * as redisKeys from "./pages/redis-keys";
import * as redisServer from "./pages/redis-server";
import * as queues from "./pages/queues";
import * as bucket from "./pages/bucket";
import * as filePreview from "./pages/file-preview";
import * as documents from "./pages/documents";
import * as documentsShape from "./pages/documents-shape";
import * as search from "./pages/search";
import * as vectorsMap from "./pages/vectors-map";
import * as vectorsChecks from "./pages/vectors-checks";
import * as agents from "./pages/agents";
import * as settings from "./pages/settings";

export const dataPages: DataPageModule[] = [home, sqlRows, sqlStructure, sqlConsole, warehouseTable, warehousePictures, redisKeys, redisServer, queues, bucket, filePreview, documents, documentsShape, search, vectorsMap, vectorsChecks, agents, settings];
export const dataPageById = new Map(dataPages.map((page) => [page.meta.id, page]));
