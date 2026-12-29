# -*- coding: utf-8 -*-
"""生成《教研室成员操作说明》Word 文档"""
import os
from docx import Document
from docx.shared import Pt, RGBColor, Cm
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT
from docx.oxml.ns import qn

OUT = r"D:\教学工作\2026\月工作总结以及工作计划\教研室成员操作说明.docx"

doc = Document()

# ---------- 全局样式：正文宋体五号，标题黑体 ----------
normal = doc.styles["Normal"]
normal.font.name = "宋体"
normal.font.size = Pt(10.5)
normal._element.rPr.rFonts.set(qn("w:eastAsia"), "宋体")
normal.paragraph_format.space_after = Pt(4)
normal.paragraph_format.line_spacing = 1.25

for sec in doc.sections:
    sec.top_margin = Cm(2.2)
    sec.bottom_margin = Cm(2.2)
    sec.left_margin = Cm(2.4)
    sec.right_margin = Cm(2.4)


def set_run(run, name="宋体", size=10.5, bold=False, color=None):
    run.font.name = name
    run.font.size = Pt(size)
    run.bold = bold
    run._element.rPr.rFonts.set(qn("w:eastAsia"), name)
    if color:
        run.font.color.rgb = RGBColor(*color)
    return run


def para(text="", size=10.5, bold=False, name="宋体", align=None, indent=0,
         space_before=0, space_after=4, color=None):
    p = doc.add_paragraph()
    if align:
        p.alignment = align
    p.paragraph_format.space_before = Pt(space_before)
    p.paragraph_format.space_after = Pt(space_after)
    if indent:
        p.paragraph_format.left_indent = Cm(indent)
    if text:
        set_run(p.add_run(text), name=name, size=size, bold=bold, color=color)
    return p


def h1(text):
    para(text, size=15, bold=True, name="黑体", space_before=14, space_after=6,
         color=(0x1F, 0x3A, 0x5F))


def h2(text):
    para(text, size=12, bold=True, name="黑体", space_before=10, space_after=4,
         color=(0x25, 0x63, 0xEB))


def bullet(text, indent=0.6):
    p = doc.add_paragraph()
    p.paragraph_format.left_indent = Cm(indent)
    p.paragraph_format.space_after = Pt(3)
    set_run(p.add_run("· " + text))
    return p


def code_block(lines):
    p = doc.add_paragraph()
    p.paragraph_format.left_indent = Cm(0.8)
    p.paragraph_format.space_before = Pt(4)
    p.paragraph_format.space_after = Pt(6)
    p.paragraph_format.line_spacing = 1.15
    for i, line in enumerate(lines):
        if i:
            p.add_run().add_break()
        set_run(p.add_run(line), name="Consolas", size=9.5, color=(0x33, 0x33, 0x33))
    return p


def table(headers, rows, widths=None):
    t = doc.add_table(rows=1, cols=len(headers))
    t.style = "Table Grid"
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    for i, htxt in enumerate(headers):
        cell = t.rows[0].cells[i]
        cell.text = ""
        set_run(cell.paragraphs[0].add_run(htxt), name="黑体", size=10, bold=True)
    for row in rows:
        cells = t.add_row().cells
        for i, val in enumerate(row):
            cells[i].text = ""
            set_run(cells[i].paragraphs[0].add_run(str(val)), size=10)
    if widths:
        for r in t.rows:
            for i, w in enumerate(widths):
                r.cells[i].width = Cm(w)
    return t


# ============================================================ 正文
para("月度工作总结与计划系统", size=20, bold=True, name="黑体",
     align=WD_ALIGN_PARAGRAPH.CENTER, space_after=2)
para("教研室成员操作说明", size=15, bold=True, name="黑体",
     align=WD_ALIGN_PARAGRAPH.CENTER, space_after=10, color=(0x25, 0x63, 0xEB))

table(["项目", "说明"], [
    ["系统网址", "http://8.138.41.74/"],
    ["适用对象", "各教研室全体教师（成员）"],
    ["填写周期", "每月一次：当月工作总结 + 下月工作计划"],
    ["是否需要账号", "不需要，选择教研室与姓名即可"],
], widths=[3.2, 12.0])

# ---- 一
h1("一、这个系统是做什么的")
para("以前每个月的总结与计划，要各自写 Word、发邮件、再由主任手动合并。现在流程改成：")
code_block([
    "每位老师在网上填写自己的「本月工作总结 + 下月工作计划」",
    "            ↓  系统自动保存",
    "本教研室成员【全部提交】后",
    "            ↓  系统自动完成",
    "自动汇总成规范 Word 文档  →  自动发送给教研室主任与二级学院",
])
para("您只需要做一件事：上网填两段文字并点提交。汇总、排版、发邮件都由系统自动完成。", bold=True)

# ---- 二
h1("二、操作步骤（3 分钟上手）")

h2("第 1 步：打开网页")
para("浏览器（推荐 Chrome 或 Edge）输入网址：")
para("http://8.138.41.74/", bold=True, color=(0x25, 0x63, 0xEB), indent=0.6)

h2("第 2 步：选择「总结月份 + 教研室 + 姓名」")
table(["填写项", "怎么填"], [
    ["总结月份", "默认是当前月份，一般不用改。填 8 月就选「2026-08」"],
    ["教研室", "选择您所在的教研室（如「计算机教研室」）"],
    ["姓名", "选择您的名字（必须先选教研室，姓名列表才会出现）"],
], widths=[3.0, 12.2])
para("提示：月份的含义是——选「8 月」= 填写 8 月的工作总结 + 9 月的工作计划。"
     "页面上会显示一行提示帮您确认。", indent=0.6, color=(0xB4, 0x53, 0x09))

h2("第 3 步：填写「本月工作总结」")
para("填写本月实际完成的工作。建议分行、每条一件事，方便系统归纳。", indent=0.6)

h2("第 4 步：填写「下月工作计划」")
para("填写下个月打算做的工作，尽量注明时间节点（如“10 月中旬前”）。", indent=0.6)

h2("第 5 步：点「提交」")
para("提交成功后会提示，并在下方显示您刚提交的内容。", indent=0.6)

h2("第 6 步：需要时生成「个人优化文档」（可选）")
para("提交后下方会出现「✨ 我的个人优化文档」区域，可以：", indent=0.6)
bullet("点「生成 / 更新」→ 系统用大模型把您的文字润色成规范公文样式的 Word")
bullet("点「下载」→ 保存到自己电脑")
bullet("点「发送到邮箱」→ 直接发给教研室主任与二级学院")

# ---- 三
h1("三、怎么写（填写规范与范例）")

h2("3.1 本月工作总结——建议写这几类")
table(["类别", "举例"], [
    ["教学任务", "完成 X 个班级《XX》课程教学，共 XX 学时"],
    ["教研活动", "参加集体备课 X 次、公开课 / 听课评课 X 节"],
    ["课题与科研", "《XX》课题本月进展：开题 / 中期 / 结题准备；发表论文 X 篇"],
    ["竞赛与实训", "指导学生参加 XX 竞赛（校级 / 省级），获 XX 奖"],
    ["教学常规", "教案检查、作业批改检查、命题与阅卷等"],
    ["存在的不足", "如实写 1—2 条（如“实训设备不足影响实训进度”）"],
], widths=[3.0, 12.2])

para("范例（可直接参考）：", bold=True, space_before=6)
code_block([
    "1. 完成 7 个班级《信息技术》课程教学任务，共 112 学时；",
    "2. 参加教研室集体备课 2 次，主讲公开课 1 节并组织评课；",
    "3. 完成省自然 / 省社科课题申报材料撰写并提交；",
    "4. 指导学生参加湖南省信息素养比赛校赛，2 人获校一等奖；",
    "5. 完成期中教学检查、教案与作业批改自查；",
    "6. 不足：实训机房设备老旧，部分实训项目开展受限。",
])

h2("3.2 下月工作计划——建议写这几类")
table(["类别", "举例"], [
    ["教学任务", "完成 X 个班级《XX》课程教学，共 XX 学时"],
    ["教研活动", "组织集体备课 X 次，主题：XX"],
    ["课题推进", "推进《XX》课题结题材料，X 月中旬前完成初稿"],
    ["竞赛辅导", "组织学生备战 XX 竞赛（省级），每周辅导 X 次"],
    ["常规工作", "期中教学检查、期末考试命题与阅卷安排"],
], widths=[3.0, 12.2])

para("范例：", bold=True, space_before=6)
code_block([
    "1. 完成 7 个班级《信息技术》课程教学任务，共 112 学时；",
    "2. 组织集体备课 2 次，重点研讨《XX》课程教学方案；",
    "3. 完成 2026 年度湖南省职业教育与成人教育学会科研规划课题申报；",
    "4. 带学生备战湖南省信息素养省赛，每周集中辅导 2 次；",
    "5. 完成期中教学检查与期末试卷命题准备工作。",
])

h2("3.3 填写小技巧")
bullet("✅ 分行、编号：每行一条，系统汇总时更容易归纳")
bullet("✅ 写具体数字：班级数、学时数、次数、人数、时间节点")
bullet("✅ 写实情：存在问题如实写，不要空着")
bullet("❌ 不要写大段没有分行的文字（系统归纳效果会变差）")
bullet("❌ 不要写与工作无关的内容")

# ---- 四
h1("四、提交之后会发生什么")

h2("4.1 可以随时看到本教研室进度")
para("页面上有「📊 本教研室提交进度」卡片，显示例如：", indent=0.6)
code_block(["计算机教研室 2026年9月：已提交   4 / 4     ✅ 全员已提交"])
bullet("未满员时：显示进度（如 3/4），提醒还没提交的老师")
bullet("全员提交后：显示「本教研室本月已全部提交，系统会自动汇总生成 Word 文档并发送至"
       "二级学院指定邮箱，无需人工操作」")

h2("4.2 系统自动完成的工作（不需要您做）")
para("第 4 位老师提交后，系统自动：", indent=0.6)
bullet("把全教研室的内容汇总归纳，生成《XX教研室X月工作总结及X月工作计划》规范 Word 公文")
bullet("自动邮件发送给：教研室主任邮箱 + 二级学院指定负责人邮箱")
para("所以：只要您按时提交，剩下的不用管。", bold=True, indent=0.6)

# ---- 五
h1("五、修改、查看与常见疑问")

h2("5.1 填错了 / 想补充怎么办？")
para("直接在页面上重新填写并再次提交即可——系统会覆盖更新该月份您的内容，不会产生重复。", indent=0.6)
para("注意：如果您所在教研室已经全员提交、系统已汇总发送，重新提交后需要管理员在后台"
     "重新生成并发送一次，才能把最新内容发出去。所以尽量在提交前检查一遍。",
     indent=0.6, color=(0xB4, 0x53, 0x09))

h2("5.2 刷新页面后，为什么看不到我上次提交的内容了？")
para("这是有意设计的：避免同一台电脑上其他人打开页面就看到您提交的内容。", indent=0.6)
para("查看方法：点击「📌 我已提交的内容」卡片右上角的「查看我已提交的内容」按钮，"
     "系统会自动带出您上次提交的内容。", indent=0.6, bold=True)

h2("5.3 换了一台电脑或浏览器，还能看到自己的内容吗？")
para("可以。重新选择「月份 + 教研室 + 姓名」，系统就会显示您该月已提交的内容。", indent=0.6)

h2("5.4 需要注册账号吗？")
para("不需要。系统按「教研室 + 姓名 + 月份」识别您的提交。", indent=0.6)

h2("5.5 什么时候提交？")
para("系统记录每次提交 / 修改的时间。请在本月月底前完成提交（具体截止时间以教研室主任通知为准），"
     "以免影响全教研室汇总。", indent=0.6)

h2("5.6 手机上能填吗？")
para("可以，界面会自动适配；但建议用电脑填写，输入大段文字更方便。", indent=0.6)

h2("5.7 「个人优化文档」和「教研室汇总文档」有什么区别？")
table(["文档", "内容", "谁生成", "发给谁"], [
    ["个人优化文档", "只含您自己的总结与计划，大模型润色成规范公文", "您自己在页面上点「生成」（可选）", "教研室主任 + 二级学院"],
    ["教研室汇总文档", "全教研室所有人内容归纳成一篇", "系统自动生成", "教研室主任 + 二级学院"],
], widths=[2.8, 5.4, 4.0, 3.2])

# ---- 六
h1("六、快速上手（一页速查）")
code_block([
    "① 打开网址   http://8.138.41.74/",
    "② 选择       总结月份 → 教研室 → 姓名",
    "③ 填写       「本月工作总结」（分行、每条一事）",
    "④ 填写       「下月工作计划」（分行、注明时间节点）",
    "⑤ 点「提交」  完成！",
    "⑥ 可选       生成「个人优化文档」→ 下载 / 发送",
    "",
    "查看已提交内容：点「查看我已提交的内容」按钮",
    "修改已提交内容：重新填写后再次提交（自动覆盖）",
])

# ---- 七
h1("七、温馨提示")
for i, txt in enumerate([
    "不需要账号密码，但请勿让他人代填（内容代表您本人的工作总结）。",
    "务必选对自己的姓名，否则会占用他人的提交名额、导致汇总出错。",
    "月份别选错：选「8 月」是写 8 月总结 + 9 月计划。",
    "建议先在记事本写好、再粘贴到网页，避免网络中断导致内容丢失。",
    "提交后请看一眼「本教研室提交进度」，确认自己的名字已计入。",
    "有任何问题（看不到自己名字、网页打不开、提交失败），请联系教研室主任或系统管理员。",
], 1):
    p = doc.add_paragraph()
    p.paragraph_format.left_indent = Cm(0.6)
    p.paragraph_format.space_after = Pt(3)
    set_run(p.add_run("%d. %s" % (i, txt)))

para("本说明由系统管理员维护。系统网址、邮件收件人等如发生变化，以最新通知为准。",
     size=9, color=(0x88, 0x88, 0x88), space_before=14,
     align=WD_ALIGN_PARAGRAPH.CENTER)

doc.save(OUT)
print("已生成：" + OUT)
print("段落数：" + str(len(doc.paragraphs)))
