import { useState } from "react";
import "./OperatorConsole.css";

import ActivityConsole from "./ActivityConsole";
import ContainerConsole from "./ContainerConsole";
import EvidenceConsole from "./EvidenceConsole";
import ReportConsole from "./ReportConsole";

export default function OperatorConsole({
    output,
    buildStatus,
    containers
}) {

    const [tab,setTab] = useState("activity");

    return (

        <>

            <div
                style={{
                    display:"flex",
                    gap:"8px",
                    marginBottom:"12px"
                }}
            >

                <button className="btn-secondary" onClick={()=>setTab("activity")}>
                    Activity
                </button>

                <button className="btn-secondary" onClick={()=>setTab("containers")}>
                    Containers
                </button>

                <button className="btn-secondary" onClick={()=>setTab("evidence")}>
                    Evidence
                </button>

                <button className="btn-secondary" onClick={()=>setTab("reports")}>
                    Reports
                </button>

            </div>

            {tab==="activity" && (
                <ActivityConsole
                    output={output}
                    buildStatus={buildStatus}
                />
            )}

            {tab==="containers" && (
                <ContainerConsole
                    containers={containers}
                />
            )}

            {tab==="evidence" && (
                <EvidenceConsole/>
            )}

            {tab==="reports" && (
                <ReportConsole/>
            )}

        </>

    );

}
