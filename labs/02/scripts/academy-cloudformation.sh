#!/usr/bin/env bash
set -euo pipefail
umask 077
source labs/02/scripts/academy-operator.sh
source "$LAB_CFN_WORK/venv/bin/activate"
export LAB_INSTANCE_PROFILE=LabInstanceProfile LAB_LAMBDA_ROLE_NAME=LabRole
nonce=$(python -c 'import secrets; print(secrets.token_hex(8))')
export LAB_TASKCAT_STACK="nt548-cfn-$nonce"
export LAB_ARTIFACT_BUCKET="nt548-lab-cfn-$nonce"
bucket="$LAB_ARTIFACT_BUCKET"
stack="$LAB_TASKCAT_STACK"
evidence="$RUNNER_TEMP/nt548-cfn-evidence.txt"
scripts="$PWD/labs/01/scripts"
cd "$LAB_CFN_WORK/source"
aws s3api create-bucket --bucket "$bucket" >/dev/null
cleanup_cfn() {
    local result=$?
    trap - EXIT
    local err="$LAB_CFN_WORK/describe.err"
    if aws cloudformation describe-stacks --stack-name "$stack" --query 'Stacks[0].StackStatus' --output text 2>"$err"; then
        if [[ "$result" -ne 0 ]]; then
            aws cloudformation describe-stack-events --stack-name "$stack" \
                --query 'StackEvents[?ResourceStatus==`CREATE_FAILED`].[LogicalResourceId,ResourceStatusReason]' --output text || true
        fi
        echo "Removing stack $stack"
        aws cloudformation delete-stack --stack-name "$stack"
        aws cloudformation wait stack-delete-complete --stack-name "$stack"
        echo 'PASS deleted CloudFormation root and child stacks' | tee -a "$evidence"
    elif ! grep -q 'does not exist' "$err"; then
        echo "Failed to check cleanup of $stack" >&2
        exit 1
    fi
    aws s3 rb "s3://$bucket" --force >/dev/null
    echo 'PASS removed temporary S3 bucket' | tee -a "$evidence"
    exit "$result"
}
trap cleanup_cfn EXIT
aws s3api put-public-access-block --bucket "$bucket" \
    --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
mkdir build
aws cloudformation package --template-file labs/01/cloudformation/template.yml \
    --s3-bucket "$bucket" --s3-prefix nt548/nested --output-template-file build/packaged.yml
python labs/02/codepipeline/taskcat-config.py build
cd build
echo "Taskcat stack $stack in $AWS_REGION" | tee -a "$evidence"
taskcat test run --no-delete --minimal-output
status=$(aws cloudformation describe-stacks --stack-name "$stack" --query 'Stacks[0].StackStatus' --output text)
[[ "$status" == "CREATE_COMPLETE" ]]
echo 'PASS Taskcat CREATE_COMPLETE' | tee -a "$evidence"
mapfile -t ids < <(aws cloudformation describe-stacks --stack-name "$stack" --output json \
    | jq -r '.Stacks[0].Outputs[] | select(.OutputKey | endswith("InstanceId")) | .OutputValue')
[[ ${#ids[@]} == 2 ]]
aws ec2 wait instance-status-ok --instance-ids "${ids[@]}"
for attempt in $(seq 1 30); do
    online=$(aws ssm describe-instance-information \
        --filters "Key=InstanceIds,Values=${ids[0]},${ids[1]}" \
        --query 'length(InstanceInformationList[?PingStatus==`Online`])' --output text)
    if [[ "$online" == 2 ]]; then break; fi
    sleep 8
done
[[ "$online" == 2 ]]
python "$scripts/verify.py" --stack "$stack" --operator-cidr "$LAB_OPERATOR_CIDR" --region "$AWS_REGION" | tee -a "$evidence"
