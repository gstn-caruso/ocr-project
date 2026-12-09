require "open3"

module ConventionalCommits
  HEADER = /\A(?<type>[a-z][a-z0-9-]*)(?:\([^\s()]+\))?(?<breaking>!)?: \S.*\z/
  BREAKING_FOOTER = /^BREAKING(?: |-)CHANGE: \S/

  def self.header(message)
    HEADER.match(message.lines.first.to_s.chomp)
  end

  def self.in_range(range)
    output, status = Open3.capture2("git", "log", "--no-merges", "-z", "--format=%h%x00%B", "--end-of-options", range, "--")
    abort "No se pudo leer el historial de #{range}." unless status.success?

    output.delete_suffix("\0").split("\0", -1).each_slice(2)
  end

  def self.release_bump(message)
    commit = header(message)
    return unless commit
    return :major if commit[:breaking] || message.match?(BREAKING_FOOTER)

    case commit[:type]
    when "feat" then :minor
    when "fix", "perf" then :patch
    end
  end
end

if $PROGRAM_NAME == __FILE__
  commits = ARGV.empty? ? [[nil, STDIN.read]] : ConventionalCommits.in_range(ARGV.fetch(0))
  invalid = commits.reject { |_, message| ConventionalCommits.header(message) }

  if invalid.any?
    invalid.each { |sha, message| warn [sha, message.lines.first.to_s.strip].compact.join(" ") }
    abort "Usá Conventional Commits. Ejemplo: fix(ocr): corrige el orden de lectura"
  end
end
