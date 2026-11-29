import {readFile} from "node:fs/promises";
import {spawn} from "node:child_process";
import {createInterface} from "node:readline";
import {fileURLToPath} from "node:url";
import {recordsPath} from "./config.mjs";
import {queryDischarges,updateDischarges} from "./discharge-batch.mjs";
async function main(){
 const [command,...args]=process.argv.slice(2);
 if(!["query","update"].includes(command))throw Error("Usage: node batch/cli.mjs query|update [--input file] [--dry-run]");
 let inputFile,dry=false;
 for(let i=0;i<args.length;i++){if(args[i]==="--input"&&args[i+1])inputFile=args[++i];else if(args[i]==="--dry-run")dry=true;else throw Error("Unknown argument");}
 let raw;if(inputFile)raw=await readFile(inputFile,"utf8");else{const chunks=[];for await(const c of process.stdin)chunks.push(c);raw=Buffer.concat(chunks).toString("utf8");}
 const input=JSON.parse(raw.replace(/^\uFEFF/,"")),path=await recordsPath();
 if(process.platform!=="win32")throw Error("File access requires Windows");
 const child=spawn("powershell.exe",["-NoProfile","-NonInteractive","-File",fileURLToPath(new URL("./windows-file-access.ps1",import.meta.url)),"-Path",path],{stdio:["pipe","pipe","pipe"],windowsHide:true});
 child.stderr.pipe(process.stderr);child.stdin.on("error",()=>{});
 const done=new Promise((resolve,reject)=>{child.once("error",reject);child.once("close",resolve);});done.catch(()=>{});
 const lines=createInterface({input:child.stdout});let result;
 try{
  const first=await lines[Symbol.asyncIterator]().next();
  if(first.done)throw Error("Cannot acquire record file lock or read file");
  const csv=Buffer.from(first.value,"base64").toString("utf8");
  if(command==="query"){result=queryDischarges(csv,input);child.stdin.end("\n");}
  else{const plan=updateDischarges(csv,input);result={...plan.result,dryRun:dry};child.stdin.end((dry?"":Buffer.from(plan.append,"utf8").toString("base64"))+"\n");}
 }catch(e){child.stdin.end();await done;throw e;}
 if(await done!==0)throw Error("Record file operation failed");
 console.log(JSON.stringify(result));
}
main().catch(e=>{console.error(e.message);process.exitCode=1;});
