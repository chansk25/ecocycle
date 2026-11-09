// Distribute a fixed voucher discount over quantity-one reserved devices.
// Keep every Stripe line positive and preserve the exact server payable total.
export function discountedLineAmounts(prices: number[], discount: number): number[] {
  if (!Number.isSafeInteger(discount) || discount < 0 || !prices.length ||
    prices.some(p => !Number.isSafeInteger(p) || p < 1)) throw Error('Invalid voucher amounts.');
  if (prices.reduce((a,b)=>a+b,0)-discount < Math.max(200,prices.length)) throw Error('Voucher payment is below minimum.');
  let remaining=discount;
  const result=prices.map(price=>{const applied=Math.min(remaining,price-1);remaining-=applied;return price-applied;});
  if(remaining!==0) throw Error('Voucher cannot be allocated.');
  return result;
}
