# ec2-power-control

A small web page for starting and stopping EC2 instances, so people can power their VMs on and off without an AWS login.

People sign in with Google Workspace (or another SAML provider). They see only the instances you've tagged, and can only start or stop them.

## How it works

1. API Gateway serves the page from a Lambda function.
2. The page signs the user in through Cognito, which hands off to your SAML provider and returns a 30-minute token.
3. API Gateway checks that token on every call to `POST /api`.
4. The Lambda checks the user's email against your allow-list, then lists, starts or stops instances tagged `PowerControl=true`.

## Requirements

- Terraform 1.5 or later
- AWS credentials that can manage Lambda, API Gateway, Cognito, IAM and CloudWatch Logs, plus EC2 tags if you set `instance_ids`
- Admin access to Google Workspace or another SAML provider (optional, see [Without SAML](#without-saml))

## Deploy

**1. Create the AWS side**

```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # then edit it
terraform init
terraform apply
```

Keep the `saml_acs_url` and `saml_entity_id` it prints for the next step.

**2. Create the SAML app**

In Google Admin, go to **Apps > Web and mobile apps > Add app > Add custom SAML app**.

| Setting | Value |
| --- | --- |
| ACS URL | `saml_acs_url` |
| Entity ID | `saml_entity_id` |
| Name ID format | EMAIL |
| Name ID | Basic Information > Primary email |
| Attribute mapping | Primary email → `email` |

Download the IdP metadata XML, and turn on **User access** for the people who need it. With another provider, use the same values and send the user's email as an attribute named `email`.

**3. Connect the two**

Save the metadata as `terraform/idp-metadata.xml`, add this to `terraform.tfvars`, and run `terraform apply` again:

```hcl
saml_metadata_file = "./idp-metadata.xml"
```

**4. Tag your instances**

List them in `instance_ids`, or tag them yourself:

```bash
aws ec2 create-tags --resources i-0123456789abcdef0 --tags Key=PowerControl,Value=true
```

Open the `page_url` from the Terraform output and sign in.

### Without SAML

Skip steps 2 and 3 and add users to Cognito directly. Each one gets an email with a temporary password. Their email must also be in `allowed_emails`.

```bash
aws cognito-idp admin-create-user \
  --user-pool-id "$(terraform output -raw user_pool_id)" \
  --username alice \
  --user-attributes Name=email,Value=alice@example.com
```

### App launcher tile

To open the page from the Google app menu, set `allow_idp_initiated = true`, apply, and paste the `saml_start_url` output into the SAML app's **Start URL**. This also accepts sign-ins that didn't start on your page, so leave it off if you don't need the tile.

## Settings

| Variable | Default | Purpose |
| --- | --- | --- |
| `allowed_emails` | required | Who can use the page |
| `region` | `us-east-1` | Region your instances are in |
| `name` | `ec2-power-control` | Name for the AWS resources |
| `page_title` | `EC2 VMs` | Heading on the page |
| `tag_key` | `PowerControl` | Tag that puts an instance on the page |
| `instance_ids` | `[]` | Instances for Terraform to tag |
| `saml_metadata_file` | `null` | SAML metadata XML |
| `saml_provider_name` | `GoogleWorkspace` | Provider name in Cognito |
| `allow_idp_initiated` | `false` | Allow app launcher sign-in |
| `log_retention_days` | `90` | How long to keep logs |

## Day to day

- **Add or remove a person:** edit `allowed_emails` and apply. Removal takes effect as soon as the apply finishes.
- **Add or remove a VM:** change its tag. The page updates within about 15 seconds.
- **See who did what:** every start and stop is logged with the user's email in the CloudWatch log group `/aws/lambda/ec2-power-control`.
- **Remove everything:** run `terraform destroy`. Your instances are left alone, apart from tags Terraform added.

## Security notes

- Everyone on the allow-list can control every tagged instance. There are no per-user permissions.
- IAM limits start and stop to tagged instances, so a bug in the code can't reach your other VMs. Anyone who can edit EC2 tags can add instances to the page.
- The page address is public, but shows no instance details until an allowed user signs in.
- Don't commit your Terraform state, `terraform.tfvars` or metadata XML. `.gitignore` already covers them.

## Troubleshooting

- **"not authorized" after signing in:** the email isn't in `allowed_emails`, or your provider isn't sending it as `email`.
- **`InsufficientInstanceCapacity`:** AWS has no free capacity for that instance type in that zone right now. Try again later.
- **A VM goes back to stopped after starting:** if its disk uses a customer-managed KMS key, the Lambda role also needs permission to use that key.

## License

[MIT](LICENSE), © 2026 Daniel
