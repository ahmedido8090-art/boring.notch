#!/usr/bin/env ruby
# Registers source files in boringNotch.xcodeproj with a valid Xcode ID.
#   scripts/add_to_xcodeproj.rb <target: app|helper|tests> <path/relative/to/repo> ...
# Files inside a synchronized folder (Settings, LiveActivities, extensions,
# private, Shared, boringNotchTests, BoringNotchXPCHelper) need no registration.
require 'xcodeproj'
root = File.expand_path('..', __dir__)
project = Xcodeproj::Project.open(File.join(root, 'boringNotch.xcodeproj'))
names = { 'app' => 'boringNotch', 'helper' => 'BoringNotchXPCHelper', 'tests' => 'boringNotchTests' }
target = project.targets.find { |t| t.name == names.fetch(ARGV.shift) }
synchronized = %w[boringNotch/components/Settings boringNotch/components/LiveActivities boringNotch/extensions boringNotch/private
                  Shared boringNotchTests BoringNotchXPCHelper]
ARGV.each do |rel|
  next puts("skipped (synchronized folder, picked up automatically): #{rel}") if synchronized.any? { |dir| rel.start_with?(dir + '/') }
  next puts("already registered: #{rel}") if project.files.any? { |f| f.real_path.to_s == File.join(root, rel) }
  ref = project.main_group.new_reference(File.join(root, rel))
  ref.source_tree = 'SOURCE_ROOT'
  ref.path = rel
  target.add_file_references([ref])
  puts "added #{rel}"
end
project.save
