export const branded = import.meta.env.VITE_PORTAL_BRAND === 'saysoh'
export const providerName = branded ? 'Saysoh' : import.meta.env.VITE_PROVIDER_NAME?.trim() || window.location.host
