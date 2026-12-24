cd "$(git rev-parse --show-toplevel)" || exit 1

{
    echo "===== AWS CLI AND AUTHENTICATION ====="
    if command -v aws >/dev/null 2>&1; then
        aws --version
        aws sts get-caller-identity
    else
        echo "FAIL: AWS CLI not installed"
    fi

    echo
    echo "===== AZURE CLI AND AUTHENTICATION ====="
    if command -v az >/dev/null 2>&1; then
        az version --output table
        az account show --output table
    else
        echo "FAIL: Azure CLI not installed"
    fi

    echo
    echo "===== GCP CLI AND AUTHENTICATION ====="
    if command -v gcloud >/dev/null 2>&1; then
        gcloud version
        gcloud auth list --filter=status:ACTIVE --format="table(account,status)"
        gcloud config get-value project
    else
        echo "FAIL: Google Cloud CLI not installed"
    fi

}
