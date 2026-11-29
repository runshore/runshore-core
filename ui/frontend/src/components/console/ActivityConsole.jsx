export default function ActivityConsole({
    output,
    buildStatus
}) {

    return (

        <div className="action-section operator-console">

            <h3>Activity</h3>

            <div className="operator-console-body">

                <pre>
                    {output || "Waiting for operator activity..."}
                </pre>

            </div>

            <div
                style={{
                    marginTop: "12px",
                    fontSize: "11px",
                    color: "#A4AAB3"
                }}
            >
                Pipeline Status:&nbsp;
                <strong>{buildStatus}</strong>
            </div>

        </div>

    );

}
