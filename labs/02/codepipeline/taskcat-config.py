"""Write CloudFormation deploy and Taskcat input files from CodeBuild variables."""

import json
import os
from pathlib import Path
import sys

directory = Path(sys.argv[1])
parameters = {
    "OperatorCidr": os.environ["LAB_OPERATOR_CIDR"],
    "OperatorPublicKey": os.environ["LAB_OPERATOR_PUBLIC_KEY"],
    "InstanceProfile": os.environ["LAB_INSTANCE_PROFILE"],
    "LambdaRoleName": os.environ["LAB_LAMBDA_ROLE_NAME"],
}
config = {
    "project": {
        "name": "nt548-lab-cfn",
        "regions": [os.environ["AWS_DEFAULT_REGION"]],
        "s3_bucket": os.environ["LAB_ARTIFACT_BUCKET"],
    },
    "tests": {"network": {"template": "packaged.yml", "parameters": parameters}},
}
(directory / "parameters.json").write_text(json.dumps({"Parameters": parameters}), encoding="utf-8")
(directory / ".taskcat.yml").write_text(json.dumps(config), encoding="utf-8")
