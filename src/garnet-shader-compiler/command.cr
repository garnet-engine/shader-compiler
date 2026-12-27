require "option_parser"

module Garnet::ShaderCompiler
  # The `garnet-shaders` command line, which `garnet shaders` runs.
  module Command
    USAGE = <<-TEXT
      Usage: garnet shaders build [DIR ...] [--check] [--stats] [--include PATH ...]

      Compiles the Slang programs listed in each DIR/shaders.json (default:
      ./shaders) for Vulkan, Metal and OpenGL, and regenerates their Crystal
      modules. With --check, writes nothing and exits 3 when outputs are stale.
      With --stats, stdout contains a JSON report of static SPIR-V counts
      per entry point and backend family. Build messages go to stderr.
      Each --include adds a module search path after the configured ones; the
      garnet CLI passes the shaders directories of the project's dependencies.
      TEXT

    # Runs the command and returns the exit status.
    def self.run(arguments : Array(String), output : IO = STDOUT, errors : IO = STDERR) : Int32
      arguments = arguments.dup
      unless arguments.shift? == "build"
        errors.puts USAGE
        return 2
      end
      report = nil
      check = false
      help = false
      dirs = [] of String
      includes = [] of String
      OptionParser.parse(arguments) do |parser|
        parser.banner = USAGE
        parser.on("--stats", "Report static SPIR-V counts as JSON") { report = InstructionReport.new }
        parser.on("--check", "Report stale outputs without writing") { check = true }
        parser.on("--include PATH", "Search PATH for imported modules") { |path| includes << path }
        parser.on("-h", "--help", "Show this help") { help = true }
        parser.unknown_args { |before, after| dirs.concat(before + after) }
        parser.invalid_option { |flag| raise OptionParser::InvalidOption.new(flag) }
      end
      if help
        output.puts USAGE
        return 0
      end
      dirs << "shaders" if dirs.empty?
      compiler = Slang::Compiler.new
      log = report ? errors : output
      stale = dirs.flat_map { |dir| Builder.new(Config.load(dir).with_includes(includes), compiler, log, report).build(check) }
      report.try { |stats| output.puts stats.to_json }
      if check && !stale.empty?
        errors.puts "garnet shaders: out of date (run garnet shaders build):"
        stale.each { |path| errors.puts "  #{path}" }
        return 3
      end
      0
    rescue error : Error | Slang::Error | SPIRVCross::Error | SPIRV::Error | File::Error
      errors.puts "garnet shaders: #{error.message}"
      1
    rescue error : OptionParser::Exception
      errors.puts "garnet shaders: #{error.message}"
      2
    ensure
      compiler.try &.close
    end
  end
end
