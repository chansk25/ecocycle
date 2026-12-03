# 报告修改清单：屏幕照片 AI（2026-12-01）

对照的报告版本：`FYP Report 2.docx`（2026-11-30 20:48 保存）。
对应的 app 状态：只保留一个模型 `screen_v10`，手机和平板共用。

改动分三类：**必须改**（现在的文字和 app 不符）、**建议改**（加上后更完整）、**不用改**（核对过，仍然正确）。
英文段落可以直接整段替换。

---

## 一、必须改

### 1. 第 5.1.2 节 "Checking the Screen Photograph" 正文

原文从 "The Android app selects the smartphone or tablet model…" 到 "…comparison with the declared condition." 整段换成：

> The Android app uses one screen model for both smartphones and tablets and processes the photograph on the device using TensorFlow Lite. The model is a MobileNetV2 network (Sandler et al., 2018) that was fine-tuned on 5,105 public photographs of phone and tablet screens and 18 additional photographs gathered for this project. The app resizes the photograph to 384 by 384 pixels, and the model returns three separate scores for cracked glass, scratches and a display fault. The app compares each score with a limit stored in the metadata file of the model. A cracked score at or above its limit produces a Cracked result. Otherwise, a scratch score at or above its limit produces a Scratches result. A No obvious crack result requires a cracked score below a second, lower limit. Every other photograph produces an Inconclusive result, allowing the customer or collector to retake the photograph or continue with the questionnaire. A display fault is never reported as a result, because the questionnaire already records whether the display works. A high display-fault score only prevents the photograph from being described as free of cracks. The model recognises scratches as one category, so the questionnaire supplies the severity. When a scratches result is applied, an existing Light scratches or Heavy scratches answer retains the selected severity. A Flawless answer changes to Light scratches, while a Cracked answer changes to Heavy scratches. Figures 5.9 to 5.11 show model selection, the conversion of scores into a result and comparison with the declared condition.

变了什么：
- "分别选手机或平板模型" → 一个模型共用。
- "比较最高分和该类别的门槛" → 三个独立分数，各自和门槛比较。
- 删掉了 "Not screen" 类别（新模型没有这个类别）。
- 划痕轻重由问卷决定的那三句没有变。

### 2. 图 5.9 至 5.11

| 图 | 新标题 | 要重新截的代码 |
| --- | --- | --- |
| 5.9 | Figure 5.9. Selecting the screen model for the device category. | `lib/src/services/screen_photo_analyzer.dart` 第 8 至 14 行（`screenPhotoModelAsset`） |
| 5.10 | Figure 5.10. Converting the model scores into a screen result. | 同一个文件第 29 至 82 行（`screenVerdictFromScores`）。一张图放不下可以分上下两张截 |
| 5.11 | 标题不变 | `lib/src/models/screen_photo_check.dart` 第 16 至 40 行（`screenForPricing` 和 `consistencyWith`）。这段代码这次没有改，原图如果截的是这两个函数就可以继续用 |

图 5.9 和 5.10 的旧截图一定要换：旧图里有 `surface_phone`、`surface_tablet` 和已经删掉的后备逻辑。

如果想让图 5.10 仍然显示"运行推理"，可以改截 `lib/src/services/screen_photo_analyzer_native.dart` 第 133 至 157 行，标题用 "Figure 5.10. Running screen inference and converting the scores into a result."

### 3. 第 6.4 节 屏幕识别的那一段

原文从 "Screen condition assessment also remains difficult…" 到 "…before any change to the pricing rules." 整段换成：

> Screen condition assessment also remains difficult when a photograph contains glare, reflections, or damage to a screen protector. During development, an earlier version of the screen model reported an intact, switched-off screen as cracked because the dark glass reflected the photographer and the room. Adding 18 real photographs to the training data corrected the tested cases, but nine of them show one intact phone and the other nine were collected from the web. No phone-camera photograph of a cracked device was available for testing. The model also recognises scratches as a single category and identified only one of four unseen scratched screens, so the distinction between light and heavy scratches still depends on the questionnaire and the collector’s inspection. The public training photographs were supplied at 640 by 640 pixels, which limits the detection of hairline cracks. One model serves both phones and tablets, and its results were not measured separately for tablets. The model also has no category for a photograph that does not show a screen. A concrete improvement would be to collect photographs of physically inspected phones and tablets under different lighting conditions. All photographs of the same device should remain in one dataset split. Testing on previously unseen devices would then show how often the model confuses scratches, cracks, and reflections before any change to the pricing rules.

变了什么：
- 删掉 "uses separate models for phones and tablets" 和 "Tablet scratch training also draws on phone examples"（都已经不成立）。
- 加上这次实测发现的限制：反光误判、真实照片太少、划痕只认出 4 张里的 1 张、640 像素、没有"不是屏幕"的类别。
- 最后三句（未来改进）保留，只把 "each model" 改成 "the model"。

---

## 二、建议改

### 4. 第 5.2 节 Unit Testing 里的一句

原句：

> Recognition accuracy was evaluated separately using held-out photographs of phones and tablets.

这句话现在没有任何数字支持。建议删掉它，并在 Unit Testing 那段后面加一段：

> Recognition accuracy was evaluated separately from the workflow tests. The 6,182 public photographs were divided into 5,105 training, 709 validation and 368 test photographs, with near-identical photographs kept in the same group. The test photographs were not used for training. Among the handheld test photographs, the model reported 36 of 61 cracked screens as Cracked and raised no false Cracked result on 57 undamaged screens. The model used earlier in development reported 32 of the 61 cracked screens and falsely reported 6 of the 57 undamaged screens. A second check used the 18 project photographs. The model was trained three times, each time leaving out one third of these photographs, so that every photograph was scored by a model that had never seen it. None of the nine photographs of an intact screen was reported as Cracked, all five cracked screens were reported as Cracked, and one of the four scratched screens was reported as Scratches. The crack limit was raised from 0.50 to 0.75 after one intact photograph scored 0.69. This change removed the risk of that false result but reduced the cracked test screens reported from 44 to 36. For this reason, the app presents the photo result as advice, and the scratch grade remains with the questionnaire and the collector.

如果想放成表格（比如 Table 5.10: Screen Model Evaluation），数据是：

| Photographs | Original model | First retrained model | Final model |
| --- | --- | --- | --- |
| Public test, cracked screens reported as Cracked | 32 of 61 | 48 of 61 | 36 of 61 |
| Public test, undamaged screens reported as Cracked | 6 of 57 | 0 of 57 | 0 of 57 |
| Unseen project photographs, intact screens reported as Cracked | Not tested | 4 of 9 | 0 of 9 |
| Unseen project photographs, cracked screens reported as Cracked | Not tested | 5 of 5 | 5 of 5 |
| Unseen project photographs, scratched screens reported as Scratches | Not tested | 0 of 4 | 1 of 4 |

三栏分别是：最早 app 里的旧模型、只用公开照片重新训练的第一版（v7）、加入真实照片后的最终版（v10，现在 app 里的）。
注意：加了表格后，后面的表格编号和 List of Tables 要跟着更新。

说明两点，口试被问到时可以照实回答：
- 中间那一版在公开照片上抓到的碎屏最多（48），但在真实照片上把 9 张完好屏幕里的 4 张判成碎裂，所以没有采用。最终版少抓一些碎屏，换来不误报。这个取舍本身就是可以讲的内容。
- 0.75 这个门槛是看了那 9 张完好照片的分数后才定的，所以 "0 of 9" 略偏乐观。上面的英文段落已经如实写了这一点。

### 5. 第 5.1.2 节开头的介绍段（"The AI-Based Price Appraisal Module combines a rule-based pricing calculation with a screen-photo check…"）

第二章写的是"不使用需要大量数据集和图像识别的机器学习模型"（2.x 可行性分析、Development Timeline、Rule-Based AI Decision Engine 三处）。那是针对**定价**说的，但现在 app 里有一个训练过的图像模型，考官可能会问。不建议回头改第二章，在这一段末尾加一句就够：

> The price is always calculated by the pricing rules. The photo result can only adjust the screen answer that enters those rules.

### 6. 第 4.7.1 节（可改可不改）

原句 "An optional screen-photo assessment detects possible visible cracks and highlights inconsistencies with the declared condition." 把 "possible visible cracks" 改成 "possible visible cracks or scratches" 会更准确。

### 7. References 要加的条目（APA，按字母顺序插入）

三个公开数据集都是 CC BY 4.0，授权条件就是要注明出处，所以这三条建议一定要加：

> demoworkspace-0gyhr. (n.d.). Refined-mobile-tablet (Version 1) [Data set]. Roboflow Universe. Retrieved December 1, 2026, from https://universe.roboflow.com/demoworkspace-0gyhr/refined-mobile-tablet/dataset/1
>
> Likhitha S S. (n.d.). mobile_defect (Version 1) [Data set]. Roboflow Universe. Retrieved December 1, 2026, from https://universe.roboflow.com/likhitha-s-s-z0t7s/mobile_defect/dataset/1
>
> Sandler, M., Howard, A., Zhu, M., Zhmoginov, A., & Chen, L.-C. (2018). MobileNetV2: Inverted residuals and linear bottlenecks. In Proceedings of the IEEE Conference on Computer Vision and Pattern Recognition (pp. 4510–4520). https://doi.org/10.1109/CVPR.2018.00474
>
> test2. (n.d.). Mobile Damage Diagnosis (Version 1) [Data set]. Roboflow Universe. Retrieved December 1, 2026, from https://universe.roboflow.com/test2-cedxe/mobile-damage-diagnosis-14usw/dataset/1

数据集的正文引用可以加在第 4 项那段的第二句后面：
"…divided into 5,105 training, 709 validation and 368 test photographs (demoworkspace-0gyhr, n.d.; Likhitha S S, n.d.; test2, n.d.), with near-identical photographs…"

数据集的发布年份页面上没有核实过，所以写 n.d.；你打开链接如果看到年份，可以换上。

---

## 三、核对过，不用改

- **Table 5.2（AI-Based Price Appraisal Module Test Cases）**：TC05 "inconclusive 照片可以继续"、Regression 709 "Flawless 变 Light scratches，Cracked 变 Heavy scratches" 都和现在的 app 一致。"Model accuracy was assessed separately" 这句备注加了第 4 项后就有依据了。
- **第 5.2 节 Functional Testing**："An inconclusive photo result allowed the customer to continue…" 仍然成立。
- **第五章小结**："All 31 workflow checks and five regression tests passed." 不受影响。
- **第 6.1、6.3 节**："AI-assisted check"、"select a screen photograph for the AI check" 的说法仍然正确。
- **第 6.2 节 RO1**："a screen photograph alone could not reliably establish scratch severity" 仍然正确，而且第 4 项的数字正好支持它。
- **Abstract 和第 6.5 节 Conclusion**：只提到 rule-based appraisal，没有提模型数量，不用动。

---

## 四、还有一件事要你决定

18 张真实照片里有 9 张是网上找的图（5 张碎裂、4 张划痕），没有记录来源和授权，其中一张带图库水印。报告里我写的是 "collected from the web"，这是实话。这些图只用于训练，没有放进 repo 或报告。如果 12 月 11 日前有时间，用自己拍的照片替换它们再训练一次会更稳妥；不替换的话，口试被问到就照实说明。
