from pathlib import Path

path = Path("ui/frontend/src/server/proxy.js")
text = path.read_text()

old = '''        if(domainScope==="docker"){

            if(action==="REGISTER"){
                url=`${BACKEND}/api/v1/registration/register/${db}/${platform}`;
            }
            else if(action==="UNREGISTER"){
                url=`${BACKEND}/api/v1/registration/unregister/${db}/${platform}`;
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

        }'''

new = '''        if(domainScope==="docker"){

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

            // The Go backend (ui/backend/routes/registration.go) has
            // exactly ONE non-Docker registration route —
            // .../register/:database/:tool/kubernetes — shared
            // identically by both "kubernetes" and "multicloud" scope.
            // There is no separate multicloud path, and no Unregister or
            // Validate route for either scope at all. The previous
            // ?scope=kubernetes / ?scope=multicloud query-param URLs had
            // no matching backend route regardless of query string, so
            // this returns an honest not-implemented message for
            // anything but Register instead.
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

        }'''

count = text.count(old)
if count != 1:
    raise SystemExit(f"[FAIL] Expected exactly 1 match, found {count}. File left unchanged.")

path.write_text(text.replace(old, new, 1))
print("[PASS] Docker VALIDATE added; Kubernetes/multicloud registration made honest.")
