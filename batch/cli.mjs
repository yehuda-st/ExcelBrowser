import {readFile,open,appendFile,unlink,writeFile} from "node:fs/promises";
import {recordsPath} from "./config.mjs";
import {queryDischarges,updateDischarges} from "./discharge-batch.mjs";
let outputFile,errorFile;
async function main(){
 const [command,...args]=process.argv.slice(2);
 if(!["query","update"].includes(command))throw Error("Usage: node batch/cli.mjs query|update [--input file] [--dry-run]");
 let inputFile,dry=false;
 for(let i=0;i<args.length;i++){if(args[i]==="--input"&&args[i+1])inputFile=args[++i];else if(args[i]==="--output"&&args[i+1])outputFile=args[++i];else if(args[i]==="--error-output"&&args[i+1])errorFile=args[++i];else if(args[i]==="--dry-run")dry=true;else throw Error("Unknown argument");}
 let raw;if(inputFile)raw=await readFile(inputFile,"utf8");else{const chunks=[];for await(const c of process.stdin)chunks.push(c);raw=Buffer.concat(chunks).toString("utf8");}
 const input=JSON.parse(raw.replace(/^\uFEFF/,"")),path=await recordsPath();
 if(process.platform!=="win32")throw Error("File access requires Windows");
 // Exclusive creation serializes Node processes; the shared sidecar handle
 // conflicts with AHK's exclusive Windows handle in both directions.
 const gatePath=path+".batch-lock";
 const gate=await open(gatePath,"wx");
 let lock,result;
 try{
  lock=await open(path+".lock","a");
  const csv=await readFile(path,"utf8");
  if(command==="query")result=queryDischarges(csv,input);
  else{const plan=updateDischarges(csv,input);if(!dry&&plan.append)await appendFile(path,plan.append,"utf8");result={...plan.result,dryRun:dry};}
 }finally{
  try{if(lock)await lock.close();}finally{await gate.close();await unlink(gatePath);}
 }
 if(outputFile)await writeFile(outputFile,JSON.stringify(result),"utf8");else console.log(JSON.stringify(result));
}
main().catch(async e=>{console.error(e.message);process.exitCode=1;if(errorFile){try{await writeFile(errorFile,e.message,"utf8");}catch(err){console.error(err.message);}}});
