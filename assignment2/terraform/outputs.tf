# Outputs are for the terminal only. Nothing here is ever pasted into
# evidence/, because the assignment forbids instance ids and IPs in the repo.

output "web_names" {
  description = "Name tags of the converge-on-boot servers, as Ansible will see them."
  value       = aws_instance.web[*].tags.Name
}

output "web_instance_ids" {
  description = "For the SSM PingStatus check in Phase 1."
  value       = aws_instance.web[*].id
}

output "web_urls" {
  description = "For curl once the role has converged."
  value       = [for i in aws_instance.web : "http://${i.public_ip}/"]
}

output "golden_url" {
  description = "Only set during the Task 6 timing."
  value       = length(aws_instance.golden) > 0 ? "http://${aws_instance.golden[0].public_ip}/" : null
}

output "security_group_id" {
  description = "The port-80-only group shared by the web and golden instances."
  value       = aws_security_group.web.id
}
