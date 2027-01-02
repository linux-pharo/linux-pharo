# What tools/user/mruby.sh builds: mruby for the Pharo machine, every object
# LLVM bitcode, and next to it the same mruby for the machine that builds
# (the one whose output the one inside is compared with). Both have 32-bit
# integers and the same few gems: the interpreter and its compiler, mirb,
# puts, Math, and the extensions of String, Array, Hash, Range, Integer and
# Enumerable (sum). No IO and no sockets.
#
# The environment names the tools: PHARO_CC, PHARO_AR, PHARO_LD (a script
# that takes the linker's arguments) and PHARO_MUSL (the C library's PREFIX).
# PHARO_FLOAT=1 (the default of mruby.sh) is with floating point, in both builds.

module PharoGems
  def self.add(conf)
    # mirb would take readline when a header of that name is around: the
    # machine inside has none, so neither does the one outside.
    def (conf.cc).search_header_path(_name) = nil

    %w[mruby-compiler mruby-bin-mruby mruby-bin-mirb mruby-print
       mruby-string-ext mruby-array-ext mruby-hash-ext mruby-range-ext
       mruby-numeric-ext mruby-enum-ext].each { |name| conf.gem core: name }
    # Math, which has nothing to compute with where there is no floating point.
    conf.gem core: 'mruby-math' if ENV['PHARO_FLOAT'] == '1'
    conf.compilers.each do |compiler|
      compiler.defines << 'MRB_INT32'
      # The interpreter jumps through a switch, not through a table of the
      # addresses of labels, which has no form in a method.
      compiler.defines << 'MRB_USE_VM_SWITCH_DISPATCH'
      compiler.defines << 'MRB_NO_FLOAT' unless ENV['PHARO_FLOAT'] == '1'
      # mruby keeps a Float in the value itself on a 64-bit machine, without its
      # lowest bits. The 32-bit one inside cannot, so neither does the one outside.
      compiler.defines << 'MRB_WORDBOX_NO_FLOAT_TRUNCATE' if ENV['PHARO_FLOAT'] == '1'
    end
  end
end

MRuby::Build.new do |conf|
  conf.toolchain
  conf.disable_lock
  conf.gem core: 'mruby-bin-mrbc'
  PharoGems.add(conf)
end

MRuby::CrossBuild.new('pharo') do |conf|
  conf.toolchain :clang
  conf.disable_lock
  musl = ENV.fetch('PHARO_MUSL')
  conf.compilers.each do |compiler|
    compiler.command = ENV.fetch('PHARO_CC')
    compiler.flags = %W[--target=wasm32-unknown-unknown -Xclang -mlong-double-64 -fmath-errno -O2 -emit-llvm
                        -fno-strict-overflow -fno-strict-aliasing
                        -fno-delete-null-pointer-checks -nostdinc -isystem #{musl}/include]
  end
  conf.archiver.command = ENV.fetch('PHARO_AR')
  conf.linker.command = ENV.fetch('PHARO_LD')
  conf.linker.flags = []
  conf.linker.libraries = []
  PharoGems.add(conf)
end
