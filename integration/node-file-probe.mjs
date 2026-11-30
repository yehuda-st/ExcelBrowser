import {appendFile,open,readFile} from "node:fs/promises";
import {spawnSync} from "node:child_process";
import assert from "node:assert/strict";
const path="server/ci-records.csv";
const before=await readFile(path);
try {
 await appendFile(path,Buffer.alloc(0));
 console.log("NODE_APPEND_OPEN: PASS");
 // Append a valid blank line, preserving all existing bytes.
 await appendFile(path,"\r\n");
 assert.deepEqual(await readFile(path),Buffer.concat([before,Buffer.from("\r\n")]));
 console.log("NODE_APPEND_WRITE: PASS");
}catch(e){console.log("NODE_APPEND: FAIL",e.code,e.message);}
const lock=await open(path+".lock","a");
try {
 const ahk=process.env.ProgramFiles+"\\AutoHotkey\\v2\\AutoHotkey64.exe";
 const r=spawnSync(ahk,["/ErrorStdOut","integration/node-lock-probe.ahk",path+".lock"],{encoding:"utf8",timeout:10000});
 console.log("AHK_EXCLUSIVE_WHILE_NODE_OPEN:",r.status,r.stdout,r.stderr,r.error?.message??"");
}finally{await lock.close();}
