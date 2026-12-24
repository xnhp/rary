// Read an ELK JSON graph on stdin, lay it out with elkjs and write the
// result on stdout.  rary-elk.el runs this script.
import ELK from "elkjs/lib/elk.bundled.js";

let input = "";
for await (const chunk of process.stdin) input += chunk;
const graph = await new ELK().layout(JSON.parse(input));
process.stdout.write(JSON.stringify(graph));
