import { parentPort, workerData } from "node:worker_threads";
import { prepareAdultFeedUnion } from "./adultBlocklist.js";

if (parentPort) parentPort.postMessage(await prepareAdultFeedUnion(workerData));
