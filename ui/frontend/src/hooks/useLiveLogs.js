import { useState, useRef, useEffect } from 'react';
import { getLatestLog, tailLog } from '../services/logApi';

/**
 * useLiveLogs — owns the Live Log modal's open/content/note state and
 * polling. Extracted from App.jsx's stopLiveLogPolling, pollLiveLog,
 * openLiveLogs, closeLiveLogs, and the two related useEffects (original
 * lines 58-63, 299-362). Fully self-contained aside from one real
 * external dependency: pipelineStatus, now owned by usePipeline()
 * rather than local state — confirmed via full grep that nothing else
 * in the app touches this hook's own state/refs.
 *
 * Deliberately kept on plain useState, not the dispatch/reducer pattern
 * an earlier draft of this file used — matches usePipeline and
 * useConnectionInfo, both already built the same way, and matches the
 * real, currently-running App.jsx.
 *
 * @param {string} pipelineStatus
 */
export default function useLiveLogs(pipelineStatus) {
    const [liveLogsOpen, setLiveLogsOpen] = useState(false);
    const [liveLogContent, setLiveLogContent] = useState('');
    const [liveLogFile, setLiveLogFile] = useState(''); // the file name for the screen (the ref below is for the poller)
    const [liveLogNote, setLiveLogNote] = useState('');
    const liveLogFileRef = useRef('');
    const liveLogOffsetRef = useRef(0);
    const liveLogIntervalRef = useRef(null);

    const stopLiveLogPolling = () => {
        if (liveLogIntervalRef.current) {
            clearInterval(liveLogIntervalRef.current);
            liveLogIntervalRef.current = null;
        }
    };

    const pollLiveLog = async () => {
        if (!liveLogFileRef.current) return;
        try {
            const data = await tailLog(liveLogFileRef.current, liveLogOffsetRef.current);
            if (data.content) {
                setLiveLogContent((prev) => prev + data.content);
            }
            if (typeof data.newOffset === 'number') {
                liveLogOffsetRef.current = data.newOffset;
            }
        } catch {
            // Transient network hiccup — next poll tick retries, no need to
            // surface every blip as an error in a 2s-interval poller.
        }
    };

    const openLiveLogs = async (kind) => {
        setLiveLogsOpen(true);
        setLiveLogContent('');
        setLiveLogNote('');
        liveLogOffsetRef.current = 0;
        liveLogFileRef.current = '';
        setLiveLogFile('');
        stopLiveLogPolling();

        try {
            const data = await getLatestLog(kind);
            if (!data.file) {
                setLiveLogNote(data.note || `No ${kind} log file found yet.`);
                return;
            }
            liveLogFileRef.current = data.file;
            setLiveLogFile(data.file);
            await pollLiveLog();
            liveLogIntervalRef.current = setInterval(pollLiveLog, 2000);
        } catch {
            setLiveLogNote('[ERROR] Could not reach the log endpoint.');
        }
    };

    const closeLiveLogs = () => {
        stopLiveLogPolling();
        setLiveLogsOpen(false);
    };

    // One final poll to catch trailing output written just before a long
    // orchestrator call completes, then stop — avoids polling forever after
    // the pipeline has actually finished.
    useEffect(() => {
        if (pipelineStatus === 'IDLE' && liveLogIntervalRef.current) {
            pollLiveLog().finally(stopLiveLogPolling);
        }
    }, [pipelineStatus]);

    useEffect(() => {
        return () => stopLiveLogPolling();
    }, []);

    return {
        liveLogsOpen,
        liveLogContent,
        liveLogNote,
        liveLogFileRef,
        liveLogFile,
        openLiveLogs,
        closeLiveLogs,
    };
}
