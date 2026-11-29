desc "Deploy main to the server without uploading Git LFS objects"
task :deploy do
  sh "env", "GIT_LFS_SKIP_PUSH=1", "git", "push", "server", "main"
end
