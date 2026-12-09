require_relative "conventional_commits"

VERSION_FILE = File.expand_path("../VERSION", __dir__)
STABLE_VERSION = /\A(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\z/

def read_git(*arguments)
  output, status = Open3.capture2("git", *arguments)
  abort "Falló git #{arguments.join(' ')}." unless status.success?

  output.strip
end

def git(*arguments)
  system("git", *arguments, exception: true)
end

def publish_release(tag, previous_tag)
  return if system("gh", "release", "view", tag, out: File::NULL, err: File::NULL)

  arguments = ["--verify-tag", "--generate-notes", "--title", tag]
  arguments += ["--notes-start-tag", previous_tag] if previous_tag
  system("gh", "release", "create", tag, *arguments, exception: true)
end

def next_version(version, tag)
  bumps = ConventionalCommits.in_range("#{tag}..HEAD").filter_map do |_, message|
    ConventionalCommits.release_bump(message)
  end
  major, minor, patch = version.split(".").map(&:to_i)

  if bumps.include?(:major)
    "#{major + 1}.0.0"
  elsif bumps.include?(:minor)
    "#{major}.#{minor + 1}.0"
  elsif bumps.include?(:patch)
    "#{major}.#{minor}.#{patch + 1}"
  end
end

abort "La publicación requiere un árbol de trabajo limpio." unless read_git("status", "--porcelain").empty?

version = File.read(VERSION_FILE).strip
abort "VERSION debe contener una versión estable con formato X.Y.Z." unless STABLE_VERSION.match?(version)

release_tags = read_git("tag", "--merged=HEAD", "--sort=-version:refname", "--list", "v*").lines.map(&:chomp)
release_tags.select! { |tag| STABLE_VERSION.match?(tag.delete_prefix("v")) }
latest_tag, previous_tag = release_tags
current_tag = "v#{version}"

if latest_tag.nil?
  git "tag", current_tag
  git "push", "origin", "refs/tags/#{current_tag}"
  publish_release(current_tag, nil)
  exit
end

unless latest_tag == current_tag && read_git("show", "#{current_tag}:VERSION") == version
  abort "VERSION (#{version}) no coincide con la última etiqueta en main (#{latest_tag})."
end

# Retrying after a failed GitHub request can publish the tag already pushed.
publish_release(current_tag, previous_tag)
updated_version = next_version(version, current_tag)
unless updated_version
  puts "Los cambios desde #{current_tag} no requieren una publicación."
  exit
end

tag = "v#{updated_version}"
File.write(VERSION_FILE, "#{updated_version}\n")
git "add", "--", VERSION_FILE
git "commit", "-m", "chore(release): #{tag}"
git "tag", tag
git "push", "--atomic", "origin", "HEAD:refs/heads/main", "refs/tags/#{tag}"
publish_release(tag, current_tag)
