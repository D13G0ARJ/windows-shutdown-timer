import React from 'react';
import { createRoot } from 'react-dom/client';
import '@fontsource-variable/inter';
import './styles.css';
import App from './App.jsx';

document.documentElement.lang = (navigator.language || 'es').slice(0, 2);
createRoot(document.getElementById('root')).render(<App />);
