require "test_helper"

# PlaybookAssembler: сборка multi-OS YAML из ветвлений плейбука (hosts каждого
# блока = os_type ветвления, порядок — секции по id, плеи по position) и
# объединение переменных всех плеев с приоритетом первого вхождения.
class PlaybookAssemblerTest < ActiveSupport::TestCase
  def build_playbook(name)
    pb = Playbook.create!(name: name)
    [pb, pb.sections.create!(os_type: "linux_hosts"), pb.sections.create!(os_type: "winbox")]
  end

  test "assemble: порядок ветвлений и плеев, hosts переопределяется ОС ветвления" do
    pb, linux, winbox = build_playbook("pb-as-#{SecureRandom.hex(3)}")
    p1 = Play.create!(name: "as-p1", os_type: "linux_hosts", content: "---\n- name: A\n  tasks:\n    - debug: { msg: a }\n")
    p2 = Play.create!(name: "as-p2", os_type: "linux_hosts", content: "---\n- name: B\n  vars:\n    v1: b\n  tasks:\n    - debug: { msg: b }\n")
    p3 = Play.create!(name: "as-p3", os_type: "winbox", content: "---\n- name: C\n  tasks:\n    - debug: { msg: c }\n")

    # Внутри ветвления порядок — по position, а не по созданию.
    linux.section_plays.create!(play: p2, position: 0)
    linux.section_plays.create!(play: p1, position: 1)
    winbox.section_plays.create!(play: p3, position: 0)

    docs = YAML.safe_load(PlaybookAssembler.assemble(pb))
    assert_equal %w[B A C], docs.map { |d| d["name"] }
    assert_equal %w[linux_hosts linux_hosts winbox], docs.map { |d| d["hosts"] }
  end

  test "assemble: пустые ветвления пропускаются" do
    pb, linux = build_playbook("pb-empty-#{SecureRandom.hex(3)}")
    p1 = Play.create!(name: "as-e1", os_type: "linux_hosts", content: "---\n- name: Only\n  tasks:\n    - debug: { msg: x }\n")
    linux.section_plays.create!(play: p1, position: 0)

    docs = YAML.safe_load(PlaybookAssembler.assemble(pb))
    assert_equal ["Only"], docs.map { |d| d["name"] }
  end

  test "assemble: плейбук без плеев — AssemblyError" do
    pb, = build_playbook("pb-none-#{SecureRandom.hex(3)}")
    error = assert_raises(PlaybookAssembler::AssemblyError) { PlaybookAssembler.assemble(pb) }
    assert_match(/нет плеев/, error.message)
  end

  test "assemble: битый YAML в плею — AssemblyError с именем плея" do
    pb, linux = build_playbook("pb-bad-#{SecureRandom.hex(3)}")
    bad = Play.create!(name: "as-bad", os_type: "linux_hosts", content: "---\n- name: [unclosed\n")
    linux.section_plays.create!(play: bad, position: 0)

    error = assert_raises(PlaybookAssembler::AssemblyError) { PlaybookAssembler.assemble(pb) }
    assert_match(/as-bad/, error.message)
  end

  test "variables_for: объединение переменных всех плеев, первое вхождение побеждает" do
    pb, linux, winbox = build_playbook("pb-vars-#{SecureRandom.hex(3)}")
    p1 = Play.create!(name: "as-v1", os_type: "linux_hosts", content: "---\n- name: V1\n  vars:\n    shared: first\n    only_a: a\n  tasks: []\n")
    # Плей без vars: и плей с пустым содержимым переменных не дают.
    p2 = Play.create!(name: "as-v2", os_type: "winbox", content: "---\n- name: V2\n  tasks:\n    - debug: { msg: no-vars }\n")
    p3 = Play.create!(name: "as-v3", os_type: "winbox")
    p4 = Play.create!(name: "as-v4", os_type: "winbox", content: "---\n- name: V4\n  vars:\n    shared: second\n    only_b: b\n  tasks: []\n")
    linux.section_plays.create!(play: p1, position: 0)
    winbox.section_plays.create!(play: p2, position: 0)
    winbox.section_plays.create!(play: p3, position: 1)
    winbox.section_plays.create!(play: p4, position: 2)

    assert_equal [
      ["shared", "first"],
      ["only_a", "a"],
      ["only_b", "b"]
    ], PlaybookAssembler.variables_for(pb)
  end
end
