/**
 * [INPUT]: 依赖步骤用量、RecipeEditing、详情状态模型和启食设计系统。
 * [OUTPUT]: 提供单条用量的数量步进与输入编辑面板。
 * [POS]: 详情页用量胶囊打开的紧凑编辑面板，保存后刷新详情。
 * [PROTOCOL]: Update this header on change, then check AGENTS.md
 */
import SwiftUI

struct RecipeUseAmountSheet: View {
    @Bindable var model: RecipeDetailViewModel
    let usage: Recipe.IngredientUsage
    @Environment(\.dismiss) private var dismiss
    @State private var quantity: String

    init(model: RecipeDetailViewModel, usage: Recipe.IngredientUsage) {
        self.model = model
        self.usage = usage
        _quantity = State(initialValue: RecipeEditQuantity.format(usage.quantityValue))
    }

    private var value: Double? {
        let text = quantity.replacingOccurrences(of: ",", with: ".")
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, parts.count == 1 || parts[1].count <= 1,
              let value = Double(text), (try? RecipeEditing.normalizedQuantity(value)) != nil else { return nil }
        return value
    }

    private var unitDisplay: String {
        (usage.quantityModifier ?? "") + usage.quantityUnit
    }

    var body: some View {
        ZStack {
            QiShiPaperTextureBackground().ignoresSafeArea()
            VStack(alignment: .leading, spacing: 20) {
                header
                scaleCard
                if let error = model.saveError {
                    Text(error).font(.footnote).foregroundStyle(QiShiColor.statusError)
                }
                QiShiButton(role: .primary, background: .brand) {
                    guard let value else { return }
                    if model.saveIngredientUse(ingredientID: usage.ingredientID, useIndex: usage.useIndex, quantity: value) {
                        dismiss()
                    }
                } label: {
                    Text("common.save")
                }
                .disabled(value == nil)
            }
            .padding(.horizontal, 22)
            .padding(.top, 22)
            .padding(.bottom, 16)
        }
        .presentationDragIndicator(.visible)
        .presentationDetents([.height(280)])
        .onAppear { model.saveError = nil }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("recipeDetail.edit.amountSubtitle")
                    .font(QiShiTypography.microLabel(size: 11, weight: .regular)).foregroundStyle(QiShiColor.textMuted)
                Text(usage.name)
                    .font(QiShiTypography.numericSheetTitle).foregroundStyle(QiShiColor.textPrimary)
            }
            Spacer()
            Button { dismiss() } label: {
                QiShiIconView(icon: .close, size: 16, isDecorative: true, tint: QiShiColor.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(QiShiColor.surfaceSubtle, in: Circle())
                    .overlay(Circle().stroke(QiShiColor.borderSubtle, lineWidth: 1))
            }
            .accessibilityLabel(Text("common.close"))
        }
    }

    private var scaleCard: some View {
        HStack(spacing: 10) {
            adjustmentButton(.minus, delta: -0.5, identifier: "recipe-edit-decrease", label: "recipeDetail.edit.decrease")
            VStack(spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    TextField("recipeDetail.edit.quantity", text: $quantity)
                        .font(QiShiTypography.numericInputHero).monospacedDigit()
                        .multilineTextAlignment(.center).keyboardType(.decimalPad)
                        .fixedSize(horizontal: true, vertical: false)
                        .layoutPriority(1)
                        .accessibilityIdentifier("recipe-edit-quantity")
                    if !unitDisplay.isEmpty {
                        Text(unitDisplay)
                            .font(.subheadline).foregroundStyle(QiShiColor.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity)
                Text("recipeDetail.edit.adjustHint")
                    .font(QiShiTypography.microLabel(size: 10, weight: .regular)).foregroundStyle(QiShiColor.textMuted)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            adjustmentButton(.plus, delta: 0.5, identifier: "recipe-edit-increase", label: "recipeDetail.edit.increase")
        }
        .padding(.horizontal, 18).padding(.vertical, 20)
        .background(QiShiColor.reliefFace, in: RoundedRectangle(cornerRadius: QiShiRadius.card))
        .overlay(RoundedRectangle(cornerRadius: QiShiRadius.card).stroke(QiShiColor.borderSubtle, lineWidth: 1))
    }

    private func adjustmentButton(_ icon: QiShiIcon, delta: Double, identifier: String, label: LocalizedStringKey) -> some View {
        Button { adjust(delta) } label: {
            QiShiIconView(icon: icon, size: 20, isDecorative: true)
                .frame(width: 46, height: 46)
                .background(QiShiColor.surfaceRaised, in: Circle())
                .overlay(Circle().stroke(QiShiColor.borderSubtle, lineWidth: 1))
                .shadow(color: QiShiColor.shadowPrimary.opacity(0.06), radius: 4, y: 2)
        }
        .accessibilityIdentifier(identifier)
        .accessibilityLabel(Text(label))
    }

    private func adjust(_ delta: Double) {
        quantity = RecipeEditQuantity.format(max(0.5, (value ?? 0) + delta))
    }
}

enum RecipeEditQuantity {
    static func format(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...1)).locale(Locale(identifier: "en_US_POSIX")))
    }
}
