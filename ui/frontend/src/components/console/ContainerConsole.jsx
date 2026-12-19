export default function ContainerConsole({ containers }) {

    return (

        <div className="action-section">

            <h3>Containers</h3>

            <table className="console-table">

                <thead>
                    <tr>
                        <th>Name</th>
                        <th>Status</th>
                    </tr>
                </thead>

                <tbody>

                    {containers.length === 0 ? (

                        <tr>
                            <td colSpan="2">
                                No containers running
                            </td>
                        </tr>

                    ) : (

                        containers.map((c, index) => (

                            <tr key={index}>
                                <td>{c.name}</td>
                                <td>{c.status}</td>
                            </tr>

                        ))

                    )}

                </tbody>

            </table>

        </div>

    );

}
