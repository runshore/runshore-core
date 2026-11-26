from pathlib import Path

path = Path("ui/frontend/src/server/proxy.js")
text = path.read_text()

old = '''    else if(type==="REGISTRATION"){

        const db=req.body.database
            ? req.body.database.toLowerCase()
            : "postgres";

        if(domainScope==="docker"){

            if(action==="REGISTER"){
                url=`${BACKEND}/api/v1/register/${platform}/${db}`;
            }
            else if(action==="UNREGISTER"){
                url=`${BACKEND}/api/v1/unregister/${platform}/${db}`;
            }
            else{
                return res.status(400).json({
                    success:false,
                    error:`Unknown Docker registration action: ${action}`
                });
            }

        } else if(domainScope==="kubernetes") {

            if(action==="REGISTER"){
                url=`${BACKEND}/api/v1/register/${platform}/${db}?scope=kubernetes`;
            }
            else if(action==="UNREGISTER"){
                url=`${BACKEND}/api/v1/unregister/${platform}/${db}?scope=kubernetes`;
            }
            else{
                return res.status(400).json({
                    success:false,
                    error:`Unknown Kubernetes registration action: ${action}`
                });
            }

        } else if(domainScope==="multicloud") {

            if(action==="REGISTER"){
                url=`${BACKEND}/api/v1/register/${platform}/${db}?scope=multicloud`;
            }
            else if(action==="UNREGISTER"){
                url=`${BACKEND}/api/v1/unregister/${platform}/${db}?scope=multicloud`;
            }
            else{
                return res.status(400).json({
                    success:false,
                    error:`Unknown multicloud registration action: ${action}`
                });
            }

        } else {
            return res.status(400).json({
                success:false,
                error:`Unsupported registration scope: ${domainScope}`
            });
        }

    }'''

new = '''    else if(type==="REGISTRATION"){

        const db=req.body.database
            ? req.body.database.toLowerCase()
            : "postgres";

        // Corrected against the real Go routes in
        // ui/backend/routes/registration.go — the previous version built
        // /api/v1/register/{tool}/{db} (wrong prefix AND reversed param
        // order); the real routes are under /api/v1/registration/ with
        // {database} first, {tool} second. Confirmed 404 live before this
        // fix — every REGISTER/UNREGISTER call through the UI was hitting
        // a URL that never existed, even though direct curl calls to the
        // Go backend's real routes worked fine all along.
        if(domainScope==="docker"){

            if(action==="REGISTER"){
                url=`${BACKEND}/api/v1/registration/register/${db}/${platform}`;
            }
            else if(action==="UNREGISTER"){
                url=`${BACKEND}/api/v1/registration/unregister/${db}/${platform}`;
            }
            else if(action==="VALIDATE"){
                url=`${BACKEND}/api/v1/registration/validate/${db}/${platform}`;
            }
            else{
                return res.status(400).json({
                    success:false,
                    error:`Unknown Docker registration action: ${action}`
                });
            }

        } else if(domainScope==="kubernetes" || domainScope==="multicloud") {

            // The Go backend has exactly ONE non-Docker registration
            // route — .../register/:database/:tool/kubernetes — shared
            // identically by both "kubernetes" and "multicloud" scope;
            // there is no separate multicloud path, and no Unregister or
            // Validate route for either scope at all. Returning an honest
            // not-implemented message for anything but Register, instead
            // of building a URL — as the previous ?scope=kubernetes /
            // ?scope=multicloud query-param versions did — that has no
            // matching backend route regardless of query string.
            if(action==="REGISTER"){
                url=`${BACKEND}/api/v1/registration/register/${db}/${platform}/kubernetes`;
            }
            else{
                return res.status(200).json({
                    success:false,
                    output:`[NOT IMPLEMENTED] Only REGISTER has a Kubernetes registration route currently. ${action} for ${platform}+${db} under ${domainScope} scope isn't wired on the backend.`
                });
            }

        } else {
            return res.status(400).json({
                success:false,
                error:`Unsupported registration scope: ${domainScope}`
            });
        }

    }'''

count = text.count(old)
if count != 1:
    raise SystemExit(f"[FAIL] Expected exactly 1 match, found {count}. File left unchanged. Paste the current REGISTRATION block back — it may have been edited since this script was written.")

path.write_text(text.replace(old, new, 1))
print("[PASS] REGISTRATION block corrected.")
